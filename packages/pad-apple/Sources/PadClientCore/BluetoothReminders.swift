#if os(iOS)
import CoreBluetooth
import Observation
import PadProtocol
import PadReminderTransport
import Security
import UIKit
@preconcurrency import UserNotifications

/// Restores only an explicitly enabled link, even when iOS launches without a scene.
@MainActor @Observable
public final class BluetoothReminders: NSObject, @preconcurrency CBCentralManagerDelegate,
                                       @preconcurrency CBPeripheralDelegate, UNUserNotificationCenterDelegate {
    public static let shared = BluetoothReminders()
    public private(set) var enabled = false
    public private(set) var status = ""
    public private(set) var code: String?
    public var authenticate: (@MainActor (String) async -> Bool)?
    nonisolated private static let notificationID = "yunpad.bluetooth.dialog"
    private static let enabledKey = "yunpad.bluetooth.enabled"
    nonisolated private static let shownKey = "yunpad.bluetooth.lastShown"
    private let center = UNUserNotificationCenter.current()
    private var pairing: ReminderPairing?
    private var request: UUID?
    private var timeout: Task<Void, Never>?
    private var link: ReminderLink?
    private var manager: CBCentralManager?
    private var device: CBPeripheral?
    private var mailbox: CBCharacteristic?
    private var signal: CBCharacteristic?
    private var inbox = ReminderLink.Inbox()
    private var latest: ReminderLink.Update? { inbox.latest }
    private var response: CheckedContinuation<Bool, Never>?
    private var responseTimeout: Task<Void, Never>?

    private override init() { super.init() }

    public func bootstrap() {
        center.delegate = self
        guard !enabled, UserDefaults.standard.bool(forKey: Self.enabledKey),
              let saved = ReminderKeychain.load() else { return }
        enabled = true
        start(saved)
    }

    public func bind(_ client: PadLANClient) {
        client.onReminderOffer = { [weak self] request, service, key in
            guard let self, self.enabled, self.request == request, let pairing = self.pairing,
                  let link = try? pairing.link(service: service, peer: key) else { return }
            self.request = nil
            self.pairing = nil
            self.code = link.code
            self.start(link)
            self.armTimeout(seconds: 120, message: "配对超时，请重新开启。")
        }
        client.onReminderStop = { [weak self] service in
            guard let self, self.link?.service == service else { return }
            self.reset("Mac 已停止后台提醒。")
        }
    }

    public func enable(_ client: PadLANClient) {
        guard !enabled, client.isConnected, client.supportsBluetoothReminders,
              let session = client.activeSessionID else { return }
        bind(client)
        enabled = true
        let token = UUID()
        request = token
        status = "等待通知权限"
        Task { @MainActor in
            let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            guard enabled, request == token else { return }
            guard allowed else { reset("请在系统设置中允许云板发送通知。"); return }
            let identity = ReminderPairing()
            pairing = identity
            guard client.activeSessionID == session, client.pendingApprovalRequest == nil,
                  client.send(.reminderPair(request: token, publicKey: identity.publicKey)) else {
                reset("请连接 Mac 后重试。")
                return
            }
            status = "等待 Mac 返回蓝牙码"
            armTimeout(seconds: 12, message: "未收到配对响应，请检查 Mac 端云板。")
        }
    }

    private func armTimeout(seconds: Int, message: String) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.reset(message)
        }
    }

    public func disable(_ client: PadLANClient) {
        if let link {
            if client.isConnected, client.supportsBluetoothReminders {
                client.send(.reminderStop(service: link.service))
            }
            _ = write(.disable(subscription: inbox.subscription))
        }
        reset("")
    }

    private func reset(_ message: String) {
        enabled = false
        timeout?.cancel()
        pairing = nil
        request = nil
        code = nil
        link = nil
        UserDefaults.standard.removeObject(forKey: Self.enabledKey)
        ReminderKeychain.clear()
        manager?.delegate = nil
        if manager?.state == .poweredOn {
            manager?.stopScan()
            if let device { manager?.cancelPeripheralConnection(device) }
        }
        manager = nil
        clearConnection()
        status = message
    }

    private func clearConnection() {
        device?.delegate = nil
        device = nil
        signal = nil
        mailbox = nil
        inbox = .init()
        finishResponse(false)
        removeNotification()
    }

    private func start(_ link: ReminderLink) {
        self.link = link
        status = "正在连接附近的 Mac"
        manager = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "yunpad.reminders." + link.service.uuidString
        ])
    }

    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard central === manager,
              let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
        device = restored
        restored.delegate = self
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        guard central.state == .poweredOn else {
            if central.state == .unauthorized { reset("请在系统设置中允许云板使用蓝牙。"); return }
            if central.state == .poweredOff || central.state == .resetting { clearConnection() }
            status = "等待蓝牙开启"
            return
        }
        if let device, device.state == .connected {
            discover(device)
        } else if device?.state != .connecting {
            clearConnection()
            scan()
        }
    }

    private func scan() {
        guard let manager, manager.state == .poweredOn, let link else { return }
        status = code == nil ? "等待 Mac 蓝牙连接。如已重启 Mac 端，请关闭后重新开启。" : "请在 Mac 菜单栏核对并开启"
        manager.scanForPeripherals(withServices: [CBUUID(nsuuid: link.service)])
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, device == nil else { return }
        central.stopScan()
        device = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, device === peripheral else { return }
        discover(peripheral)
    }

    private func discover(_ peripheral: CBPeripheral) {
        guard let link else { return }
        status = "正在验证蓝牙连接"
        peripheral.discoverServices([CBUUID(nsuuid: link.service)])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        reconnect(central, peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        reconnect(central, peripheral)
    }

    private func reconnect(_ central: CBCentralManager, _ peripheral: CBPeripheral) {
        guard central === manager, peripheral === device else { return }
        clearConnection()
        scan()
    }

    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard device === peripheral, let link,
              invalidatedServices.contains(where: { $0.uuid == CBUUID(nsuuid: link.service) }) else { return }
        manager?.cancelPeripheralConnection(peripheral)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device, let link else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(nsuuid: link.service) })
        else { manager?.cancelPeripheralConnection(peripheral); return }
        peripheral.discoverCharacteristics([CBUUID(string: ReminderLink.mailbox), CBUUID(string: ReminderLink.signal)],
                                           for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device else { return }
        mailbox = service.characteristics?.first { $0.uuid == CBUUID(string: ReminderLink.mailbox) }
        signal = service.characteristics?.first { $0.uuid == CBUUID(string: ReminderLink.signal) }
        guard error == nil, mailbox != nil, let signal else { manager?.cancelPeripheralConnection(peripheral); return }
        if signal.isNotifying { subscribe() }
        else { peripheral.setNotifyValue(true, for: signal) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                           error: Error?) {
        guard peripheral === device, characteristic === signal else { return }
        guard error == nil, characteristic.isNotifying else { manager?.cancelPeripheralConnection(peripheral); return }
        subscribe()
    }

    private func subscribe() {
        inbox = .init()
        if !write(.subscribe(inbox.subscription)), let device { manager?.cancelPeripheralConnection(device) }
    }

    private func write(_ request: ReminderLink.Request) -> Bool {
        guard let device, device.state == .connected, let mailbox, let data = try? link?.encode(request),
              data.count <= device.maximumWriteValueLength(for: .withResponse) else { return false }
        device.writeValue(data, for: mailbox, type: .withResponse)
        return true
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, characteristic === mailbox else { return }
        if response != nil { finishResponse(error == nil) }
        else if error != nil { manager?.cancelPeripheralConnection(peripheral) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === device, let mailbox, let link else { return }
        if characteristic === signal, error == nil {
            peripheral.readValue(for: mailbox)
            return
        }
        guard characteristic === mailbox else { return }
        guard error == nil, let data = mailbox.value, let update = try? link.update(data) else {
            manager?.cancelPeripheralConnection(peripheral)
            return
        }
        guard inbox.accept(update) else { return }
        if code != nil {
            guard ReminderKeychain.save(link) else { reset("无法安全保存蓝牙配对，请重新开启。"); return }
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
            timeout?.cancel()
            code = nil
        }
        status = "蓝牙已连接，可在后台接收提醒"
        removeNotification()
        if UIApplication.shared.applicationState != .active { notifyIfNeeded() }
    }

    public func enteredBackground() { notifyIfNeeded() }

    private func removeNotification() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    private func notifyIfNeeded() {
        guard enabled, let latest, let prompt = latest.prompt,
              UserDefaults.standard.string(forKey: Self.shownKey) != prompt.id.uuidString else { return }
        let foreground = UserDefaults.standard.bool(forKey: "yunpad.requireBiometricForSensitiveKeys")
        let options: UNNotificationActionOptions = foreground ? [.authenticationRequired, .foreground] : [.authenticationRequired]
        let actions = [PadDialogAction.confirm, .cancel].compactMap { action -> UNNotificationAction? in
            guard let label = prompt.label(for: action) else { return nil }
            return UNNotificationAction(identifier: action.rawValue, title: label, options: options)
        }
        guard !actions.isEmpty else { return }
        let category = UNNotificationCategory(identifier: Self.notificationID, actions: actions,
                                               intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        let content = UNMutableNotificationContent()
        content.title = "云板 · " + latest.appName
        content.body = prompt.summary ?? "Mac 有一条待处理提示，请核对后操作。"
        content.categoryIdentifier = category.identifier
        content.userInfo = ["dialog": prompt.id.uuidString]
        content.sound = .default
        UserDefaults.standard.set(prompt.id.uuidString, forKey: Self.shownKey)
        center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)) { error in
            if error != nil, UserDefaults.standard.string(forKey: Self.shownKey) == prompt.id.uuidString {
                UserDefaults.standard.removeObject(forKey: Self.shownKey)
            }
        }
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == Self.notificationID,
              let raw = response.notification.request.content.userInfo["dialog"] as? String,
              let id = UUID(uuidString: raw), let action = PadDialogAction(rawValue: response.actionIdentifier) else { return }
        await respond(id: id, action: action)
    }

    private func respond(id: UUID, action: PadDialogAction) async {
        for _ in 0..<30 {
            guard enabled, latest == nil else { break }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard enabled, latest?.prompt?.id == id, let label = latest?.prompt?.label(for: action) else {
            if enabled { reportFailure() }
            return
        }
        if UserDefaults.standard.bool(forKey: "yunpad.requireBiometricForSensitiveKeys") {
            guard await authenticate?("在 Mac 上执行「" + label + "」") == true else { return }
        }
        guard response == nil, let reply = inbox.reply(id: id, action: action) else { reportFailure(); return }
        let ok = await withCheckedContinuation { continuation in
            response = continuation
            guard write(reply) else { finishResponse(false); return }
            responseTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                self?.finishResponse(false)
            }
        }
        if !ok, enabled { reportFailure() }
    }

    private func finishResponse(_ success: Bool) {
        responseTimeout?.cancel()
        let completion = response
        response = nil
        completion?.resume(returning: success)
    }

    private func reportFailure() {
        let message = "未能确认操作结果，请检查 Mac 上的弹窗。"
        status = message
        let content = UNMutableNotificationContent()
        content.title = "云板"
        content.body = message
        center.add(UNNotificationRequest(identifier: Self.notificationID + ".failure", content: content, trigger: nil))
    }
}

private enum ReminderKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "fun.yunle.pad.reminders",
         kSecAttrAccount as String: "active"]
    }

    static func save(_ link: ReminderLink) -> Bool {
        guard let data = try? JSONEncoder().encode(link) else { return false }
        clear()
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> ReminderLink? {
        var match = query
        match[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(match as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ReminderLink.self, from: data)
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}
#endif
