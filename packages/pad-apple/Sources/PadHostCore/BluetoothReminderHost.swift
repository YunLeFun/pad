#if os(macOS)
import AppKit
import CoreBluetooth
import Observation
import PadProtocol
import PadReminderTransport

/// Only an explicit Mac approval creates a peripheral or starts advertising.
@MainActor @Observable
public final class BluetoothReminderHost: NSObject, @preconcurrency CBPeripheralManagerDelegate {
    public private(set) var status = "等待核对"
    public private(set) var approved = false
    public let device: String
    public var service: UUID { link.service }
    public var code: String { link.code }
    let owner: String
    let link: ReminderLink
    private let allowed: @MainActor () -> Bool
    private let monitor = MacFocusNavigationService.DialogMonitor()
    private var manager: CBPeripheralManager?
    private var signal: CBMutableCharacteristic?
    private var central: CBCentral?
    private var subscription: UUID?
    private var revision: UInt64 = 0
    private var mailbox = Data()
    private var readSnapshot = Data()
    private var waiting = false
    private var polling: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var appObserver: NSObjectProtocol?
    private var lastPrompt: PadDialogPrompt?
    private var replying = false
    var onDisable: (() -> Void)?

    deinit {
        if let appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
        }
    }

    init(owner: String, device: String, link: ReminderLink, allowed: @escaping @MainActor () -> Bool) {
        self.owner = owner
        self.device = device
        self.link = link
        self.allowed = allowed
        super.init()
    }

    func start() {
        guard !approved else { return }
        approved = true
        status = "正在启动蓝牙"
        manager = CBPeripheralManager(delegate: self, queue: .main)
    }

    func stop() {
        clearSubscriber()
        if let manager {
            manager.delegate = nil
            if manager.state == .poweredOn {
                manager.stopAdvertising()
                manager.removeAllServices()
            }
        }
        manager = nil
        signal = nil
        onDisable = nil
    }

    private func clearSubscriber() {
        polling?.cancel()
        polling = nil
        sleepTask?.cancel()
        sleepTask = nil
        if let appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
            self.appObserver = nil
        }
        central = nil
        subscription = nil
        lastPrompt = nil
        mailbox = Data()
        readSnapshot = Data()
        waiting = false
    }

    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === manager else { return }
        clearSubscriber()
        signal = nil
        guard peripheral.state == .poweredOn else {
            status = peripheral.state == .unauthorized ? "请允许云板使用蓝牙" : "蓝牙不可用"
            return
        }
        peripheral.removeAllServices()
        let service = CBMutableService(type: CBUUID(nsuuid: link.service), primary: true)
        let wake = CBMutableCharacteristic(type: CBUUID(string: ReminderLink.signal), properties: .notify,
                                           value: nil, permissions: [])
        let data = CBMutableCharacteristic(type: CBUUID(string: ReminderLink.mailbox), properties: [.read, .write],
                                           value: nil, permissions: [.readable, .writeable])
        signal = wake
        service.characteristics = [wake, data]
        peripheral.add(service)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard peripheral === manager else { return }
        guard error == nil else { status = "蓝牙服务启动失败"; return }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service.uuid]])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard peripheral === manager else { return }
        status = error == nil ? "等待 iPhone 蓝牙连接" : "蓝牙广播失败"
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                                  didUnsubscribeFrom characteristic: CBCharacteristic) {
        guard central.identifier == self.central?.identifier, characteristic === signal else { return }
        clearSubscriber()
        status = "等待 iPhone 重新连接"
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard peripheral === manager, request.central.identifier == central?.identifier,
              request.characteristic.uuid == CBUUID(string: ReminderLink.mailbox) else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        // Never mix revisions between fragments of the same ATT long read.
        if request.offset == 0 { readSnapshot = mailbox }
        guard request.offset <= readSnapshot.count else {
            peripheral.respond(to: request, withResult: .invalidOffset)
            return
        }
        request.value = Data(readSnapshot.dropFirst(request.offset))
        peripheral.respond(to: request, withResult: .success)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let request = requests.first else { return }
        guard peripheral === manager, requests.count == 1, request.offset == 0,
              request.characteristic.uuid == CBUUID(string: ReminderLink.mailbox),
              let bytes = request.value, let message = try? link.request(bytes) else {
            peripheral.respond(to: request, withResult: .writeNotPermitted)
            return
        }
        let sender = request.central
        switch message {
        case .subscribe(let nonce):
            guard signal?.subscribedCentrals?.contains(where: { $0.identifier == sender.identifier }) == true,
                  central == nil || central?.identifier == sender.identifier else {
                peripheral.respond(to: request, withResult: .insufficientAuthorization)
                return
            }
            clearSubscriber()
            central = sender
            subscription = nonce
            status = "蓝牙已连接"
            peripheral.respond(to: request, withResult: .success)
            observe(nonce)
        case .disable(let nonce):
            guard nonce == subscription, sender.identifier == central?.identifier else {
                peripheral.respond(to: request, withResult: .insufficientAuthorization)
                return
            }
            peripheral.respond(to: request, withResult: .success)
            onDisable?()
        case let .reply(nonce, id, action):
            guard nonce == subscription, sender.identifier == central?.identifier, !replying, allowed(),
                  lastPrompt?.id == id, lastPrompt?.label(for: action) != nil else {
                peripheral.respond(to: request, withResult: .writeNotPermitted)
                return
            }
            replying = true
            Task { @MainActor [weak self] in
                guard let self, self.manager === peripheral else { return }
                defer { self.replying = false }
                let ok = self.allowed() && self.subscription == nonce && self.central?.identifier == sender.identifier
                var pressed = false
                if ok { pressed = await self.monitor.reply(id: id, action: action) }
                peripheral.respond(to: request, withResult: pressed ? .success : .unlikelyError)
            }
        }
    }

    private func observe(_ nonce: UUID) {
        if appObserver == nil {
            appObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sleepTask?.cancel()
                }
            }
        }
        polling = Task { @MainActor [weak self] in
            var initial = true
            while !Task.isCancelled {
                guard let self, self.subscription == nonce else { return }
                let app = NSWorkspace.shared.frontmostApplication
                let target = self.allowed() ? app?.bundleIdentifier ?? "" : ""
                let prompt = await self.monitor.probe(target: target)
                guard !Task.isCancelled, self.subscription == nonce else { return }
                if initial || prompt != self.lastPrompt {
                    initial = false
                    self.lastPrompt = prompt
                    self.revision += 1
                    let update = ReminderLink.Update(subscription: nonce, revision: self.revision,
                                                     prompt: prompt, appName: prompt == nil ? "" : app?.localizedName ?? "Mac")
                    if let packet = try? self.link.encode(update) {
                        self.mailbox = packet
                        self.notify()
                    }
                }
                // Adaptive polling: faster while a dialog is visible, slower when idle; app switches wake immediately.
                let intervalMs = self.lastPrompt == nil ? 3000 : 1500
                let sleeper = Task<Void, Never> {
                    try? await Task.sleep(for: .milliseconds(intervalMs))
                }
                self.sleepTask = sleeper
                _ = await sleeper.value
                self.sleepTask = nil
            }
        }
    }

    // A one-byte change signal fits every MTU. ATT long reads fetch the latest
    // authenticated value, so queued changes coalesce instead of accumulating.
    private func notify() {
        guard let manager, let signal, let central else { return }
        waiting = !manager.updateValue(Data([1]), for: signal, onSubscribedCentrals: [central])
    }

    public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        if waiting { notify() }
    }
}
#endif
