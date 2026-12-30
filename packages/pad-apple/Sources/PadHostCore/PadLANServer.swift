#if os(macOS)
import AppKit
import IOKit.pwr_mgt
import Foundation
import Network
import Observation
import PadControlTransport
import PadProtocol
import PadReminderTransport

/// Persisted record of a client device explicitly approved on this Mac.
public struct PadTrustedDevice: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public let pairedAt: Date
    public var identityPublicKey: Data?

    public init(id: String, name: String, pairedAt: Date = Date(), identityPublicKey: Data? = nil) {
        self.id = id
        self.name = name
        self.pairedAt = pairedAt
        self.identityPublicKey = identityPublicKey
    }
}

/// Live connection request waiting for explicit user approval on this Mac.
public struct PadPendingDevice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let clientID: String
    public let name: String
    public let shortCode: String

    public init(id: UUID, clientID: String, name: String, shortCode: String) {
        self.id = id
        self.clientID = clientID
        self.name = name
        self.shortCode = shortCode
    }
}

/// Transport seam allowing `PadLANServer` session and trust logic to be unit-tested without sockets.
public protocol PadHostSessionTransport: AnyObject, Sendable {
    var linkInfo: PadLinkInfo? { get }
    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void)
    func close()
}

public extension PadHostSessionTransport {
    var linkInfo: PadLinkInfo? { nil }
}

private func hostLinkInfo(from path: NWPath?, peerToPeerEnabled: Bool) -> PadLinkInfo? {
    guard let path, path.status == .satisfied else { return nil }
    var remoteAddress: String?
    var scopeInterface: String?
    if case let .hostPort(host, _) = path.remoteEndpoint {
        let rawHost: String
        switch host {
        case let .ipv4(address): rawHost = "\(address)"
        case let .ipv6(address): rawHost = "\(address)"
        case let .name(name, _): rawHost = name
        @unknown default: rawHost = "\(host)"
        }
        if let pct = rawHost.firstIndex(of: "%") {
            remoteAddress = String(rawHost[..<pct])
            let scope = String(rawHost[rawHost.index(after: pct)...])
            if !scope.isEmpty { scopeInterface = scope }
        } else {
            remoteAddress = rawHost
        }
    }
    let matchedInterface = scopeInterface.flatMap { name in
        path.availableInterfaces.first { $0.name == name }
    } ?? path.availableInterfaces.first
    let interfaceName = scopeInterface ?? matchedInterface?.name
    let isWired: Bool
    let isWiFi: Bool
    let isLoopback: Bool
    if let matchedInterface {
        isWired = matchedInterface.type == .wiredEthernet
        isWiFi = matchedInterface.type == .wifi
        isLoopback = matchedInterface.type == .loopback
    } else {
        isWired = path.usesInterfaceType(.wiredEthernet)
        isWiFi = path.usesInterfaceType(.wifi)
        isLoopback = path.usesInterfaceType(.loopback)
    }
    return PadLinkInfo.classify(
        interfaceName: interfaceName,
        isWired: isWired,
        isWiFi: isWiFi,
        isLoopback: isLoopback,
        remoteAddress: remoteAddress,
        peerToPeerEnabled: peerToPeerEnabled
    )
}

private final class NWPadHostSessionTransport: PadHostSessionTransport, @unchecked Sendable {
    let connection: NWConnection
    private let listenerUsedPeerToPeer: Bool

    var linkInfo: PadLinkInfo? {
        hostLinkInfo(from: connection.currentPath, peerToPeerEnabled: listenerUsedPeerToPeer)
    }

    init(connection: NWConnection, listenerUsedPeerToPeer: Bool) {
        self.connection = connection
        self.listenerUsedPeerToPeer = listenerUsedPeerToPeer
    }

    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void) {
        connection.send(content: data, completion: .contentProcessed { error in
            completion(error)
        })
    }

    func close() {
        connection.cancel()
    }
}

/// Bonjour / AWDL TCP server receiving authenticated commands from the YunPad iOS controller.
@MainActor
@Observable
public final class PadLANServer {
    public static let trustedDevicesKey = "yunpad.trustedDevices"
    static let maxUnauthenticatedSessions = 4

    public internal(set) var bluetoothReminder: BluetoothReminderHost? {
        didSet {
            onBluetoothReminderChanged?(bluetoothReminder)
        }
    }
    @ObservationIgnored var reminderTimeout: Task<Void, Never>?

    public private(set) var isRunning = false
    public private(set) var listeningPort: UInt16?
    public private(set) var linkInfo: PadLinkInfo?
    public private(set) var isPeerToPeerAdvertising = false
    public private(set) var connectedDeviceName: String?
    public private(set) var connectedClientID: String?
    public private(set) var isControlChannelEncrypted = false
    public internal(set) var lastCommandSummary = "等待连接"
    public internal(set) var frontmostAppName = "未知"
    public internal(set) var frontmostBundleID: String?
    public internal(set) var frontmostAppIcon: NSImage?
    public internal(set) var voiceInputActive: Bool?
    public internal(set) var followsSystemInput = false
    public internal(set) var voice: MacVoiceConfiguration
    public internal(set) var lastError: String?
    public private(set) var lastApprovalStatus: String?
    public private(set) var pendingApprovalRequestID: String?
    public internal(set) var isLiveViewActive = false
    public internal(set) var liveViewTargetTitle: String?
    public internal(set) var isFocusNavActive = false
    public internal(set) var focusNavCurrentTitle: String?
    public private(set) var trustedDevices: [PadTrustedDevice] = []
    public private(set) var pendingDevice: PadPendingDevice? {
        didSet {
            if pendingDevice != oldValue {
                onPendingDeviceChanged?(pendingDevice)
            }
        }
    }

    @ObservationIgnored public var onPendingDeviceChanged: (@MainActor (PadPendingDevice?) -> Void)?
    @ObservationIgnored public var onScreenCapturePermissionRequested: (@MainActor () -> Void)?
    @ObservationIgnored public var onBluetoothReminderChanged: (@MainActor (BluetoothReminderHost?) -> Void)?

    enum SessionAuthState: Equatable {
        case awaitingHello
        case awaitingAuthProof(clientID: String, clientName: String, identityPublicKey: Data, transcript: Data)
        case pendingApproval(clientID: String, clientName: String)
        case authorized(clientID: String, clientName: String)
    }

    final class ClientSession {
        let id: UUID
        let transport: any PadHostSessionTransport
        var incomingFile: PadFileChunk?
        var frameBuffer = PadFrameBuffer()
        var controlChannel: ControlChannel?
        var pendingIdentityPublicKey: Data?
        var supportsMotion = false
        var motion = PadMotionSnapshot(epoch: 0)
        var earlyMotion: PadMotionSnapshot?
        var authState: SessionAuthState = .awaitingHello
        var codexCatalog = CodexThreads.Catalog()
        let dialogMonitor = MacFocusNavigationService.DialogMonitor()
        var readingDialog = false
        var nextDialogRead = ContinuousClock.now
        var readingSelection = false
        var nextSelectionRead = ContinuousClock.now
        var lastLookup: CodexSelection?
        var nextLookup = ContinuousClock.now
        var listingThreads = false
        var listingProject = false
        var changingThread = false

        init(id: UUID, transport: any PadHostSessionTransport) {
            self.id = id
            self.transport = transport
        }
    }

    @ObservationIgnored let executor: any PadCommandExecutor
    @ObservationIgnored let screenCaptureProvider: any PadScreenCaptureProviding
    @ObservationIgnored let liveViewProvider: any PadLiveViewProviding
    @ObservationIgnored let focusNavProvider: any PadFocusNavigationProviding
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let hostNameProvider: @Sendable () -> String
    @ObservationIgnored let commandScheduler: @Sendable (@escaping @Sendable () -> Void) -> Void
    @ObservationIgnored let networkQueue = DispatchQueue(label: "fun.yunle.pad.server", qos: .userInteractive)
    @ObservationIgnored private var displayActivityID: IOPMAssertionID = 0
    @ObservationIgnored private let executorQueue = DispatchQueue(label: "fun.yunle.pad.injector", qos: .userInteractive)
    @ObservationIgnored private var motionListener: MotionListener?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var listenerRetry: Task<Void, Never>?
    @ObservationIgnored private var retrySeconds = 1
    @ObservationIgnored private var shouldRunListener = false
    @ObservationIgnored private var listenerUsesPeerToPeer = true

    struct PendingApproval {
        let requestID: String
        let sessionID: UUID
        let requireBiometric: Bool
        let deadline: ContinuousClock.Instant
        let timeoutTask: Task<Void, Never>
        let completion: (@MainActor (Bool, Bool, String?) -> Void)?
    }

    struct ActiveCapture {
        let captureID: String
        let sessionID: UUID
        let fullImage: CGImage
        let expiryTask: Task<Void, Never>
    }

    final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    struct ActiveLiveView {
        let streamID: String
        let sessionID: UUID
        let session: any PadLiveViewHostSession
    }

    @ObservationIgnored var sessions: [UUID: ClientSession] = [:]
    @ObservationIgnored var sessionTransports: [UUID: any PadHostSessionTransport] = [:]
    @ObservationIgnored var activeCapture: ActiveCapture?
    @ObservationIgnored var activeLiveView: ActiveLiveView?
    @ObservationIgnored var focusNavSessionID: UUID?
    @ObservationIgnored var liveViewGeneration: UInt64 = 0
    @ObservationIgnored var pendingLiveViewStartTask: Task<Void, Never>?
    @ObservationIgnored var pendingLiveViewStartSessionID: UUID?
    @ObservationIgnored var isLiveViewMouseButtonHeld = false
    @ObservationIgnored var liveViewHeldButtonLeaseTask: Task<Void, Never>?
    @ObservationIgnored var currentInputMethod: @MainActor () -> MacVoiceInputMethod? = { .current }
    @ObservationIgnored nonisolated(unsafe) var inputSourceObserver: NSObjectProtocol?
    @ObservationIgnored var readVoiceShortcut: (MacVoiceInputMethod) throws -> MacVoiceShortcut = VoiceShortcutReader.read
    @ObservationIgnored var voiceMonitor: Task<Void, Never>?
    @ObservationIgnored var authorizedSessionID: UUID? {
        didSet {
            if oldValue != authorizedSessionID {
                if oldValue != nil { cancelMicrophoneSetup() }
                finishMicrophone(notify: false)
                monitorVoiceInput(for: authorizedSessionID)
                if authorizedSessionID == nil { systemInputDidChange() }
                motionListener?.stop()
                motionListener = nil
                clearActiveLiveView(notifyClient: false)
                stopFocusNavigation(notifyClient: false)
            }
        }
    }
    @ObservationIgnored var pendingApproval: PendingApproval?
    @ObservationIgnored var heldButtonLeaseTask: Task<Void, Never>?
    @ObservationIgnored var heldButtonLeaseDuration: Duration = .seconds(3)
    @ObservationIgnored var isMouseButtonHeld = false
    @ObservationIgnored nonisolated(unsafe) var appObserver: NSObjectProtocol?
    @ObservationIgnored var frontmostApplication: NSRunningApplication?
    @ObservationIgnored var recentAppBundleIDs: [String] = []
    @ObservationIgnored var appIconCache: [String: Data] = [:]
    @ObservationIgnored var localCodexCatalog = CodexThreads.Catalog()
    @ObservationIgnored let runningAppsProvider: (@MainActor () -> [PadRunningApp])?

    var setupRoute: (any MicrophoneRoute)?
    @ObservationIgnored var setupTimer: Task<Void, Never>?
    public var configuringMicrophone: Bool { setupRoute != nil }
    public internal(set) var microphoneSetupError: String?
    var microphone: PhoneMicrophone?
    @ObservationIgnored var microphoneWatchdog: Task<Void, Never>?
    @ObservationIgnored var makeMicrophoneRoute: (MacVoiceInputMethod) -> any MicrophoneRoute = { NativeTapRoute(method: $0) }
    @ObservationIgnored var retiringMic: PhoneMicrophone?

    public init(
        executor: any PadCommandExecutor = MacCGEventInjector(),
        defaults: UserDefaults = .standard,
        screenCaptureProvider: any PadScreenCaptureProviding = MacScreenCaptureProvider(),
        liveViewProvider: any PadLiveViewProviding = MacLiveViewProvider(),
        focusNavProvider: any PadFocusNavigationProviding = MacFocusNavigationService()
    ) {
        self.executor = executor
        self.screenCaptureProvider = screenCaptureProvider
        self.liveViewProvider = liveViewProvider
        self.focusNavProvider = focusNavProvider
        self.defaults = defaults
        self.voice = MacVoiceConfiguration.load(from: defaults, initialMethod: .current)
        self.hostNameProvider = { Host.current().localizedName ?? "Mac" }
        self.runningAppsProvider = nil
        let queue = self.executorQueue
        self.commandScheduler = { work in queue.async(execute: work) }
        self.trustedDevices = Self.loadTrustedDevices(from: defaults)
        restoreVoiceSelection()
        updateFrontmostApp()
        observeFrontmostApp()
    }

    init(
        executor: any PadCommandExecutor,
        defaults: UserDefaults,
        hostNameProvider: @escaping @Sendable () -> String,
        observeWorkspace: Bool,
        commandScheduler: (@Sendable (@escaping @Sendable () -> Void) -> Void)? = nil,
        screenCaptureProvider: any PadScreenCaptureProviding = MacScreenCaptureProvider(),
        liveViewProvider: any PadLiveViewProviding = MacLiveViewProvider(),
        focusNavProvider: any PadFocusNavigationProviding = MacFocusNavigationService(),
        runningAppsProvider: (@MainActor () -> [PadRunningApp])? = nil
    ) {
        self.executor = executor
        self.screenCaptureProvider = screenCaptureProvider
        self.liveViewProvider = liveViewProvider
        self.focusNavProvider = focusNavProvider
        self.defaults = defaults
        self.voice = MacVoiceConfiguration.load(from: defaults)
        self.hostNameProvider = hostNameProvider
        self.runningAppsProvider = runningAppsProvider
        let queue = self.executorQueue
        self.commandScheduler = commandScheduler ?? { work in queue.async(execute: work) }
        self.trustedDevices = Self.loadTrustedDevices(from: defaults)
        restoreVoiceSelection(observe: observeWorkspace)
        if observeWorkspace {
            updateFrontmostApp()
            observeFrontmostApp()
        }
    }

    deinit {
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
        }
        if let appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
        }
        listenerRetry?.cancel()
        heldButtonLeaseTask?.cancel()
        liveViewHeldButtonLeaseTask?.cancel()
        listener?.cancel()
        for transport in sessionTransports.values {
            transport.close()
        }
    }

    public func start() {
        shouldRunListener = true
        guard listener == nil else { return }
        DispatchQueue.global(qos: .utility).async {
            MacCGEventInjector.cleanupStaleTemporaryFiles()
        }
        let includePeerToPeer = !(authorizedSessionID != nil && linkInfo?.medium.requiresPeerToPeer == false)
        startListener(includePeerToPeer: includePeerToPeer)
    }

    private func startListener(includePeerToPeer: Bool) {
        guard shouldRunListener, listener == nil else { return }
        listenerRetry?.cancel()
        listenerRetry = nil
        do {
            let parameters = NWParameters.tcp
            parameters.serviceClass = .responsiveData
            parameters.includePeerToPeer = includePeerToPeer
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            parameters.defaultProtocolStack.transportProtocol = tcpOptions

            let listener = try NWListener(using: parameters)
            let txt = NWTXTRecord(["os": "macos", "v": "\(PadServiceConstants.protocolVersion)"])
            listener.service = NWListener.Service(
                name: hostNameProvider(),
                type: PadServiceConstants.bonjourTCPType,
                txtRecord: txt
            )
            listenerUsesPeerToPeer = includePeerToPeer

            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor [weak self] in
                    guard let listener, self?.listener === listener else { return }
                    self?.handleListenerState(state)
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor [weak self] in
                    guard let listener, self?.listener === listener else { return connection.cancel() }
                    self?.acceptConnection(connection)
                }
            }

            self.listener = listener
            listener.start(queue: networkQueue)
        } catch {
            retryListener(after: error)
        }
    }

    private func reconfigureListener(includePeerToPeer: Bool) {
        guard shouldRunListener, listenerUsesPeerToPeer != includePeerToPeer else { return }
        listenerRetry?.cancel()
        listenerRetry = nil
        listener?.cancel()
        listener = nil
        isRunning = false
        listeningPort = nil
        isPeerToPeerAdvertising = false
        startListener(includePeerToPeer: includePeerToPeer)
    }

    private func updateListenerPeerToPeerPolicy() {
        guard shouldRunListener else { return }
        if authorizedSessionID == nil {
            reconfigureListener(includePeerToPeer: true)
        } else if let info = linkInfo {
            reconfigureListener(includePeerToPeer: info.medium.requiresPeerToPeer)
        }
    }

    // Rebuild only the listener so established sessions survive Bonjour outages.
    private func retryListener(after error: Error) {
        listener?.cancel()
        listener = nil
        isRunning = false
        listeningPort = nil
        isPeerToPeerAdvertising = false
        lastError = error.localizedDescription
        guard shouldRunListener else { return }
        let delay = retrySeconds
        retrySeconds = min(delay * 2, 30)
        listenerRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    public func stop(completion: (@MainActor () -> Void)? = nil) {
        shouldRunListener = false
        isPeerToPeerAdvertising = false
        linkInfo = nil
        stopReminder()
        listenerRetry?.cancel()
        listenerRetry = nil
        retrySeconds = 1
        cancelMicrophoneSetup()
        retiringMic?.route.close()
        retiringMic = nil
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        sessionTransports.removeAll()
        authorizedSessionID = nil
        voiceMonitor?.cancel()
        voiceMonitor = nil
        voiceInputActive = nil
        pendingDevice = nil
        connectedDeviceName = nil
        connectedClientID = nil
        isControlChannelEncrypted = false
        let cancelled = failPendingApproval(statusMessage: "服务已停止，验证已取消", notifyClient: false)
        clearActiveCapture()
        clearActiveLiveView(notifyClient: false)
        stopFocusNavigation(notifyClient: false)
        cancelHeldButtonLeases()
        for session in activeSessions {
            session.transport.close()
        }
        listener?.cancel()
        listener = nil
        isRunning = false
        listeningPort = nil
        let executor = executor
        commandScheduler {
            executor.releaseTransientInputState()
            if let completion {
                Task { @MainActor in completion() }
            }
        }
        if let cancelled { cancelled.completion?(false, false, cancelled.message) }
    }

    /// Sends an app-level confirmation prompt (optionally requiring Face ID / Touch ID on the iPhone).
    /// This only guards YunPad's own workflows and never bypasses macOS SecurityAgent system prompts.
    @discardableResult
    public func requestClientApproval(
        title: String,
        detail: String,
        requireBiometric: Bool = true,
        timeout: Duration = .seconds(60),
        completion: (@MainActor (Bool, Bool, String?) -> Void)? = nil
    ) -> String? {
        guard let sessionID = authorizedSessionID,
              let session = sessions[sessionID],
              case .authorized = session.authState else {
            lastApprovalStatus = "当前无已连接 iPhone"
            completion?(false, false, "当前无已连接 iPhone")
            return nil
        }

        // Complete state transition BEFORE invoking any superseded completion callback to avoid reentrancy bugs.
        let superseded = failPendingApproval(statusMessage: "已被新的验证请求覆盖", notifyClient: true)

        let requestID = UUID().uuidString
        let deadline = ContinuousClock.now.advanced(by: timeout)
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.pendingApproval?.requestID == requestID else { return }
            let expired = self.failPendingApproval(statusMessage: "等待 iPhone 确认超时", notifyClient: true)
            if let expired { expired.completion?(false, false, expired.message) }
        }

        pendingApproval = PendingApproval(
            requestID: requestID,
            sessionID: sessionID,
            requireBiometric: requireBiometric,
            deadline: deadline,
            timeoutTask: timeoutTask,
            completion: completion
        )
        pendingApprovalRequestID = requestID
        lastApprovalStatus = "等待 iPhone 确认…"

        send(
            .approvalRequest(
                requestID: requestID,
                title: title,
                detail: detail,
                requireBiometric: requireBiometric
            ),
            to: session
        )
        if let superseded { superseded.completion?(false, false, superseded.message) }
        return requestID
    }

    /// Reactivates the last known external target app when YunPad itself currently owns focus.
    @discardableResult
    public func reactivateFrontmostTargetIfNeeded() -> Bool {
        guard let currentBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let ownBundle = Bundle.main.bundleIdentifier,
              currentBundle.caseInsensitiveCompare(ownBundle) == .orderedSame,
              let target = frontmostApplication,
              !target.isTerminated else {
            return false
        }
        return target.activate()
    }

    public func triggerLocal(
        _ command: PadCommand,
        completion: (@MainActor (PadCommandExecutionResult) -> Void)? = nil
    ) {
        if command == .voiceTrigger {
            triggerVoice(local: true, completion: completion)
            return
        }
        lastCommandSummary = "本机触发: \(command.summary)"
        let executor = executor
        commandScheduler { [weak self] in
            let result = executor.execute(command)
            Task { @MainActor [weak self] in
                if !result.ok, let message = result.message, !message.isEmpty {
                    self?.lastError = message
                }
                completion?(result)
            }
        }
    }

    public func approvePendingDevice(id: UUID? = nil) {
        guard let pending = pendingDevice,
              id == nil || pending.id == id,
              let session = sessions[pending.id] else {
            if id == nil { pendingDevice = nil }
            return
        }

        let now = Date()
        let identityKey = session.pendingIdentityPublicKey
        if let index = trustedDevices.firstIndex(where: { $0.id == pending.clientID }) {
            trustedDevices[index].name = pending.name
            if let identityKey {
                trustedDevices[index].identityPublicKey = identityKey
            }
        } else {
            trustedDevices.append(
                PadTrustedDevice(
                    id: pending.clientID,
                    name: pending.name,
                    pairedAt: now,
                    identityPublicKey: identityKey
                )
            )
        }
        saveTrustedDevices()

        pendingDevice = nil
        promoteSessionToAuthorized(session, clientID: pending.clientID, clientName: pending.name)
    }

    public func rejectPendingDevice(id: UUID? = nil) {
        guard let pending = pendingDevice,
              id == nil || pending.id == id else { return }
        pendingDevice = nil
        guard let session = sessions[pending.id] else { return }
        let ack = PadCommand.helloAck(
            accepted: false,
            status: .rejected,
            hostName: hostNameProvider(),
            protocolVersion: PadServiceConstants.protocolVersion,
            reason: "Mac 已拒绝此设备连接"
        )
        closeSession(session, afterSending: ack)
    }

    public func revokeTrustedDevice(id clientID: String) {
        if bluetoothReminder?.owner == clientID { stopReminder() }
        trustedDevices.removeAll { $0.id == clientID }
        saveTrustedDevices()

        if let authID = authorizedSessionID,
           let session = sessions[authID],
           case let .authorized(activeClientID, _) = session.authState,
           activeClientID == clientID {
            let ack = PadCommand.helloAck(
                accepted: false,
                status: .rejected,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "Mac 已取消信任此设备"
            )
            closeSession(session, afterSending: ack)
        }
    }

    // MARK: - Internal Testable Session Seams

    @discardableResult
    func registerSession(id: UUID = UUID(), transport: any PadHostSessionTransport) -> Bool {
        let unauthenticatedCount = sessions.values.reduce(into: 0) { count, session in
            if case .authorized = session.authState { return }
            count += 1
        }
        guard unauthenticatedCount < Self.maxUnauthenticatedSessions else {
            transport.close()
            return false
        }
        sessions[id] = ClientSession(id: id, transport: transport)
        sessionTransports[id] = transport
        return true
    }

    func receiveData(_ data: Data, from sessionID: UUID) {
        guard let session = sessions[sessionID], !data.isEmpty else { return }
        session.frameBuffer.appendBytes(data)
        do {
            var decodedBatch: [PadCommand] = []
            while true {
                let isEncrypted = session.controlChannel != nil
                let maxLength = isEncrypted
                    ? PadServiceConstants.maxFrameSize + ControlChannel.overheadBytes
                    : PadServiceConstants.maxFrameSize
                guard let raw = try session.frameBuffer.nextRawPayload(maxLength: maxLength) else {
                    break
                }
                let command: PadCommand
                if isEncrypted {
                    command = try session.controlChannel!.openPayload(raw)
                } else {
                    command = try PadFrameCodec.decodePayload(raw)
                }
                // Stop draining plaintext immediately if a command transitions the session to encrypted mode.
                if !isEncrypted, case .hello = command {
                    handleIncomingCommand(command, from: sessionID)
                    guard sessions[sessionID] != nil else { return }
                    continue
                }
                decodedBatch.append(command)
            }

            var index = decodedBatch.startIndex
            while index < decodedBatch.endIndex {
                var command = decodedBatch[index]
                index += 1
                // Only fold already buffered, authorized motion. Never wait for another packet
                // or cross an axis reversal, click, scroll, or other command boundary.
                if case .authorized = session.authState,
                   case .pointerDelta(var x, var y) = command {
                    while index < decodedBatch.endIndex,
                          case let .pointerDelta(dx, dy) = decodedBatch[index],
                          x * dx >= 0, y * dy >= 0,
                          (x + dx).isFinite, (y + dy).isFinite {
                        x += dx
                        y += dy
                        index += 1
                    }
                    command = .pointerDelta(dx: x, dy: y)
                }
                handleIncomingCommand(command, from: sessionID)
                guard sessions[sessionID] != nil else { return }
            }
        } catch {
            lastError = "帧解析失败: \(error)"
            removeAndCloseSession(sessionID)
        }
    }

    func sessionDidClose(_ sessionID: UUID, errorMessage: String? = nil) {
        if let errorMessage {
            lastError = errorMessage
        }
        guard sessions.removeValue(forKey: sessionID) != nil else { return }
        sessionTransports.removeValue(forKey: sessionID)
        var cancelled: CancelledApproval?
        if authorizedSessionID == sessionID {
            authorizedSessionID = nil
            connectedDeviceName = nil
            connectedClientID = nil
            isControlChannelEncrypted = false
            linkInfo = nil
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: sessionID)
            cancelHeldButtonLeases()
            releaseTransientInputState()
            updateListenerPeerToPeerPolicy()
        }
        if pendingDevice?.id == sessionID {
            pendingDevice = nil
        }
        cancelled?.completion?(false, false, cancelled?.message)
    }

    func handleIncomingCommand(_ command: PadCommand, from sessionID: UUID) {
        guard let session = sessions[sessionID] else { return }
        // Keep high-frequency motion from invalidating the menu on every sample.
        let summary: String
        switch command {
        case .pointerDelta: summary = "移动指针"
        case .scrollDelta: summary = "滚动"
        default: summary = command.summary
        }
        if lastCommandSummary != summary { lastCommandSummary = summary }

        if case let .hello(clientID, clientName, protocolVersion, motionV1, identityPublicKey, ephemeralPublicKey) = command {
            guard case .awaitingHello = session.authState else {
                removeAndCloseSession(sessionID)
                return
            }
            session.supportsMotion = motionV1 == true
            handleHello(
                clientID: clientID,
                clientName: clientName,
                protocolVersion: protocolVersion,
                identityPublicKey: identityPublicKey,
                ephemeralPublicKey: ephemeralPublicKey,
                on: session
            )
            return
        }

        switch session.authState {
        case .awaitingHello:
            lastError = "未完成握手前收到指令，已断开"
            removeAndCloseSession(sessionID)
        case let .awaitingAuthProof(clientID, clientName, identityPublicKey, transcript):
            guard case let .authProof(signature) = command,
                  ControlIdentity.verify(signature: signature, over: transcript, publicKey: identityPublicKey) else {
                let ack = PadCommand.helloAck(
                    accepted: false,
                    status: .rejected,
                    hostName: hostNameProvider(),
                    protocolVersion: PadServiceConstants.protocolVersion,
                    reason: "设备身份验证失败，已断开连接"
                )
                closeSession(session, afterSending: ack)
                return
            }
            session.pendingIdentityPublicKey = identityPublicKey
            completeHelloAfterIdentityVerified(
                clientID: clientID,
                clientName: clientName,
                identityPublicKey: identityPublicKey,
                on: session
            )
        case .pendingApproval:
            switch command {
            case let .pasteText(requestID, _, _), let .pasteImage(requestID, _, _), let .pasteFile(requestID, _):
                send(
                    .pasteResult(
                        requestID: requestID,
                        ok: false,
                        message: "等待 Mac 端授权后才能发送"
                    ),
                    to: session
                )
            case let .screenCaptureRequest(requestID, _, _):
                send(
                    .screenCaptureError(
                        requestID: requestID,
                        reason: .captureFailed,
                        message: "等待 Mac 端授权后才能截屏"
                    ),
                    to: session
                )
            case let .screenCaptureCommit(requestID, _, _, _, _, _):
                send(
                    .screenCaptureCommitResult(
                        requestID: requestID,
                        ok: false,
                        message: "等待 Mac 端授权后才能操作"
                    ),
                    to: session
                )
            default: break
            }
        case .authorized:
            handleAuthorizedCommand(command, on: session)
        }
    }

    // MARK: - Networking

    private func acceptConnection(_ connection: NWConnection) {
        let sessionID = UUID()
        let usedP2P = listenerUsesPeerToPeer
        let transport = NWPadHostSessionTransport(connection: connection, listenerUsedPeerToPeer: usedP2P)
        guard registerSession(id: sessionID, transport: transport) else {
            return
        }

        connection.pathUpdateHandler = { [weak self] path in
            let info = hostLinkInfo(from: path, peerToPeerEnabled: usedP2P)
            Task { @MainActor [weak self] in
                guard let self, self.authorizedSessionID == sessionID else { return }
                self.linkInfo = info
                self.updateListenerPeerToPeerPolicy()
            }
        }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor [weak self] in
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    if self.authorizedSessionID == sessionID {
                        self.linkInfo = self.sessions[sessionID]?.transport.linkInfo
                        self.updateListenerPeerToPeerPolicy()
                    }
                    self.receiveLoop(on: connection, sessionID: sessionID)
                case let .failed(error):
                    self.sessionDidClose(sessionID, errorMessage: error.localizedDescription)
                case .cancelled:
                    self.sessionDidClose(sessionID)
                default:
                    break
                }
            }
        }
        connection.start(queue: networkQueue)
    }

    private func receiveLoop(on connection: NWConnection, sessionID: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            Task { @MainActor [weak self] in
                guard let self, self.sessions[sessionID] != nil else { return }
                if let data, !data.isEmpty {
                    self.receiveData(data, from: sessionID)
                    guard self.sessions[sessionID] != nil else { return }
                }
                if let error {
                    self.lastError = error.localizedDescription
                    self.removeAndCloseSession(sessionID)
                    return
                }
                if isComplete {
                    self.removeAndCloseSession(sessionID)
                    return
                }
                self.receiveLoop(on: connection, sessionID: sessionID)
            }
        }
    }

    private func handleHello(
        clientID: String,
        clientName: String,
        protocolVersion: Int,
        identityPublicKey: Data?,
        ephemeralPublicKey: Data?,
        on session: ClientSession
    ) {
        let normalizedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedClientID.isEmpty else {
            let ack = PadCommand.helloAck(
                accepted: false,
                status: .rejected,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "设备标识无效"
            )
            closeSession(session, afterSending: ack)
            return
        }

        guard protocolVersion == PadServiceConstants.protocolVersion else {
            let ack = PadCommand.helloAck(
                accepted: false,
                status: .protocolMismatch,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "协议版本不兼容（Mac v\(PadServiceConstants.protocolVersion)，设备 v\(protocolVersion)）"
            )
            closeSession(session, afterSending: ack)
            return
        }

        let displayName = clientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "iPhone" : clientName
        let existingDevice = trustedDevices.first(where: { $0.id == normalizedClientID })

        if let identityPublicKey, let ephemeralPublicKey {
            guard identityPublicKey.count == 32, ephemeralPublicKey.count == 32 else {
                let ack = PadCommand.helloAck(
                    accepted: false,
                    status: .rejected,
                    hostName: hostNameProvider(),
                    protocolVersion: PadServiceConstants.protocolVersion,
                    reason: "设备安全密钥无效"
                )
                closeSession(session, afterSending: ack)
                return
            }
            if let pinned = existingDevice?.identityPublicKey, pinned != identityPublicKey {
                let ack = PadCommand.helloAck(
                    accepted: false,
                    status: .rejected,
                    hostName: hostNameProvider(),
                    protocolVersion: PadServiceConstants.protocolVersion,
                    reason: "设备安全密钥不匹配，已拒绝连接"
                )
                closeSession(session, afterSending: ack)
                return
            }
            let handshake = ControlHandshake()
            let challenge = ControlHandshake.randomChallenge()
            guard let channel = try? handshake.deriveChannel(
                peerEphemeralPublicKey: ephemeralPublicKey,
                challenge: challenge,
                isServer: true
            ) else {
                let ack = PadCommand.helloAck(
                    accepted: false,
                    status: .rejected,
                    hostName: hostNameProvider(),
                    protocolVersion: PadServiceConstants.protocolVersion,
                    reason: "安全通道协商失败"
                )
                closeSession(session, afterSending: ack)
                return
            }
            let transcript = ControlHandshake.authTranscript(
                clientID: normalizedClientID,
                clientEphemeralPublicKey: ephemeralPublicKey,
                serverEphemeralPublicKey: handshake.publicKey,
                challenge: challenge
            )
            session.authState = .awaitingAuthProof(
                clientID: normalizedClientID,
                clientName: displayName,
                identityPublicKey: identityPublicKey,
                transcript: transcript
            )
            send(
                .helloAck(
                    accepted: false,
                    status: .challengeRequired,
                    hostName: hostNameProvider(),
                    protocolVersion: PadServiceConstants.protocolVersion,
                    reason: nil,
                    ephemeralPublicKey: handshake.publicKey,
                    challenge: challenge
                ),
                to: session
            )
            // Switch this session to encrypted framing immediately after queueing the plaintext challenge ack.
            session.controlChannel = channel
            return
        }

        // Legacy plaintext client: refuse downgrade if this clientID is already bound to an identity key.
        if existingDevice?.identityPublicKey != nil {
            let ack = PadCommand.helloAck(
                accepted: false,
                status: .rejected,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "此设备已绑定安全密钥，已拒绝明文降级连接"
            )
            closeSession(session, afterSending: ack)
            return
        }

        completeHelloAfterIdentityVerified(
            clientID: normalizedClientID,
            clientName: displayName,
            identityPublicKey: nil,
            on: session
        )
    }

    private func completeHelloAfterIdentityVerified(
        clientID normalizedClientID: String,
        clientName displayName: String,
        identityPublicKey: Data?,
        on session: ClientSession
    ) {
        if let index = trustedDevices.firstIndex(where: { $0.id == normalizedClientID }) {
            var updated = false
            if trustedDevices[index].name != displayName {
                trustedDevices[index].name = displayName
                updated = true
            }
            if let identityPublicKey, trustedDevices[index].identityPublicKey == nil {
                trustedDevices[index].identityPublicKey = identityPublicKey
                updated = true
            }
            if updated {
                saveTrustedDevices()
            }
            if pendingDevice?.id == session.id {
                pendingDevice = nil
            }
            promoteSessionToAuthorized(session, clientID: normalizedClientID, clientName: displayName)
            return
        }

        // Untrusted connection must never displace an already-authorized session.
        if let existingPending = pendingDevice, existingPending.id != session.id,
           let oldSession = sessions[existingPending.id] {
            let supersededAck = PadCommand.helloAck(
                accepted: false,
                status: .rejected,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "已有新的设备配对请求，请重新发起连接"
            )
            closeSession(oldSession, afterSending: supersededAck)
        }

        let shortCode = PadDeviceIdentity.shortCode(for: normalizedClientID)
        session.authState = .pendingApproval(clientID: normalizedClientID, clientName: displayName)
        pendingDevice = PadPendingDevice(
            id: session.id,
            clientID: normalizedClientID,
            name: displayName,
            shortCode: shortCode
        )

        send(
            .helloAck(
                accepted: false,
                status: .pendingApproval,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "请在 Mac 上允许「\(displayName)」连接（设备码 \(shortCode)）"
            ),
            to: session
        )
    }

    // Expose the installation identifier only to approved clients, never in Bonjour.
    private var installationID: UUID {
        let key = "yunpad.hostInstallationID"
        if let value = defaults.string(forKey: key), let id = UUID(uuidString: value) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: key)
        return id
    }

    private func promoteSessionToAuthorized(_ session: ClientSession, clientID: String, clientName: String) {
        if let previousID = authorizedSessionID, previousID != session.id {
            removeAndCloseSession(previousID)
        }
        if let host = bluetoothReminder, host.owner != clientID { stopReminder() }
        session.authState = .authorized(clientID: clientID, clientName: clientName)
        authorizedSessionID = session.id
        connectedDeviceName = clientName
        connectedClientID = clientID
        isControlChannelEncrypted = session.controlChannel != nil
        linkInfo = session.transport.linkInfo
        updateListenerPeerToPeerPolicy()

        send(
            .helloAck(
                accepted: true,
                status: .authorized,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: nil, hostID: installationID
            ),
            to: session
        )
        reloadVoiceShortcut()
        pushHostState()
        guard session.supportsMotion else { return }
        let id = session.id
        let includeP2P = linkInfo?.medium.requiresPeerToPeer ?? false
        motionListener = try? MotionListener(queue: networkQueue, includePeerToPeer: includeP2P) { [weak self] port, key in
            guard let self, self.authorizedSessionID == id, let active = self.sessions[id] else { return }
            self.send(.motionOffer(port: port, key: key), to: active)
        } apply: { [weak self] sample in
            guard let self, self.authorizedSessionID == id, let active = self.sessions[id],
                  case .authorized = active.authState else { return false }
            if sample.epoch == 0 { return sample.sequence == 0 }
            // A datagram may beat the TCP click or scroll start. Hold only the
            // newest cumulative sample and apply it after the matching marker.
            if sample.epoch > active.motion.epoch {
                if let old = active.earlyMotion, (old.epoch, old.sequence) >= (sample.epoch, sample.sequence) {
                    return false
                }
                active.earlyMotion = sample
                return true
            }
            guard sample.epoch == active.motion.epoch else { return false }
            self.applyMotion(sample, on: active)
            return true
        }
    }

    private func applyMotion(_ sample: PadMotionSnapshot, on session: ClientSession) {
        for command in session.motion.consume(sample) {
            handleIncomingCommand(command, from: session.id)
        }
    }

    private func handleAuthorizedCommand(_ command: PadCommand, on session: ClientSession) {
        if command == .voiceTrigger {
            triggerVoice(local: false)
            return
        }
        switch command {
        case let .ping(id):
            send(.pong(id: id), to: session)
        case .pong, .authProof:
            break
        case let .microphoneStart(id, peer):
            beginMicrophone(id: id, peer: peer, on: session)
        case let .microphoneAudio(id, packet):
            guard let mic = microphone, mic.id == id else { return }
            guard mic.receive(packet) else {
                finishMicrophone(error: "音频中断或 Mac 输入设备已改变。")
                return
            }
            if !mic.triggered {
                mic.markTriggered()
                enqueueVoice(mic.shortcut, microphoneID: mic.id)
            }
        case let .microphoneStop(id, _):
            if microphone?.id == id { finishMicrophone() }
        case .microphoneReady:
            break
        case let .motionStart(epoch):
            guard session.supportsMotion, epoch > session.motion.epoch else { return }
            session.motion = PadMotionSnapshot(epoch: epoch)
            if let early = session.earlyMotion, early.epoch <= epoch {
                session.earlyMotion = nil
                applyMotion(early, on: session)
            }
        case let .motionSync(sample):
            guard session.supportsMotion, sample.epoch > 0 else { return }
            applyMotion(sample, on: session)
        case .motionOffer, .hello, .helloAck, .hostState, .pasteResult, .composerFocusFailed, .smartActionFailed, .focusNavState,
             .runningAppsResponse, .codexSelection, .codexPage, .codexOpened, .codexArchived,
             .approvalRequest, .approvalCancelled,
             .screenCaptureFrame, .screenCaptureError, .screenCaptureCommitResult,
             .liveViewTargetsResponse, .liveViewOffer, .liveViewState, .liveViewError:
            break
        case .wakeDisplay:
            guard pendingApproval == nil else { return }
            // Refresh the same timed assertion without injecting input into the active app.
            let result = IOPMAssertionDeclareUserActivity(
                "YunPad wake display" as CFString, kIOPMUserActiveLocal, &displayActivityID
            )
            if result != kIOReturnSuccess {
                send(.smartActionFailed(message: "Mac 无法唤醒显示器。"), to: session)
            }
        case let .reminderPair(request, key):
            requestReminder(request: request, key: key, session: session)
        case let .reminderStop(service):
            if bluetoothReminder?.link.service == service { stopReminder() }
        case .reminderOffer, .dialogState:
            break
        case .dialogProbe(let request):
            guard !session.readingDialog, ContinuousClock.now >= session.nextDialogRead,
                  let target = frontmostBundleID, pendingApproval == nil else {
                send(.dialogState(request: request, prompt: nil), to: session)
                return
            }
            session.readingDialog = true
            session.nextDialogRead = .now + .seconds(1)
            Task { @MainActor [weak self, weak session] in
                guard let session, case .authorized = session.authState else { return }
                let prompt = await session.dialogMonitor.probe(target: target)
                session.readingDialog = false
                guard let self, self.sessions[session.id] === session, case .authorized = session.authState else { return }
                self.send(.dialogState(request: request, prompt: self.frontmostBundleID == target ? prompt : nil), to: session)
            }
        case let .dialogReply(id, action):
            guard pendingApproval == nil else { return }
            Task { @MainActor [weak self, weak session] in
                guard let session, self?.sessions[session.id] === session, case .authorized = session.authState,
                      self?.pendingApproval == nil else { return }
                let pressed = await session.dialogMonitor.reply(id: id, action: action)
                guard !pressed, let self, self.sessions[session.id] === session, case .authorized = session.authState else { return }
                self.send(.smartActionFailed(message: "弹窗可能已变化，请检查 Mac 后再操作。"), to: session)
            }
        case .focusNavStart:
            startFocusNavigation(for: session)
        case .focusNavStop:
            if focusNavSessionID == session.id {
                stopFocusNavigation(notifyClient: false)
            }
        case .focusNavRefresh:
            if focusNavSessionID == session.id {
                focusNavProvider.refresh()
            }
        case let .focusNavMove(direction):
            if focusNavSessionID == session.id {
                focusNavProvider.move(direction)
            }
        case .focusNavJumpToInput:
            if focusNavSessionID == session.id {
                focusNavProvider.jumpToInput()
            }
        case .focusNavActivate:
            if focusNavSessionID == session.id {
                focusNavProvider.activate()
            }
        case let .codexSelectionRequest(request):
            readSelection(request, session: session)
        case let .codexList(request, more, project):
            listThreads(request: request, more: more, project: project, session: session)
        case let .codexArchive(request, thread):
            archiveThread(request: request, thread: thread, session: session)
        case let .codexOpen(request, thread):
            openThread(request: request, thread: thread, session: session)
        case let .runningAppsRequest(requestID):
            let rawApps = runningAppsProvider?() ?? collectWorkspaceRunningApps()
            let apps = Self.prepareRunningApps(
                rawApps,
                frontmostBundleID: frontmostBundleID,
                recentBundleIDs: recentAppBundleIDs
            )
            send(.runningAppsResponse(requestID: requestID, apps: apps), to: session)
        case let .activateApp(bundleIdentifier):
            let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let executor = self.executor
            commandScheduler {
                _ = executor.activateApplication(bundleID: trimmed)
            }
        case let .liveViewTargetsRequest(requestID):
            handleLiveViewTargetsRequest(requestID: requestID, session: session)
        case let .liveViewStart(requestID, config, requestPermissionPrompt):
            handleLiveViewStart(
                requestID: requestID,
                config: config,
                requestPermissionPrompt: requestPermissionPrompt,
                session: session
            )
        case let .liveViewUpdate(streamID, config):
            handleLiveViewUpdate(streamID: streamID, config: config, session: session)
        case let .liveViewStop(streamID):
            if let active = activeLiveView,
               active.sessionID == session.id,
               streamID == nil || active.streamID == streamID {
                clearActiveLiveView(notifyClient: false)
            } else if pendingLiveViewStartSessionID == session.id, streamID == nil {
                clearActiveLiveView(for: session.id, notifyClient: false)
            }
        case let .liveViewRequestKeyframe(streamID):
            if let active = activeLiveView,
               active.sessionID == session.id,
               active.streamID == streamID {
                active.session.requestKeyframe()
            }
        case let .liveViewPointer(streamID, point, action):
            handleLiveViewPointer(streamID: streamID, point: point, action: action, session: session)
        case let .liveViewScroll(streamID, point, dx, dy, phase):
            handleLiveViewScroll(streamID: streamID, point: point, dx: dx, dy: dy, phase: phase, session: session)
        case let .liveViewActivateTarget(streamID):
            handleLiveViewActivateTarget(streamID: streamID, session: session)
        case let .screenCaptureRequest(requestID, displayID, requestPermissionPrompt):
            handleScreenCaptureRequest(
                requestID: requestID,
                displayID: displayID,
                requestPermissionPrompt: requestPermissionPrompt,
                session: session
            )
        case let .screenCaptureCommit(requestID, captureID, cropRect, annotations, action, targetBundleID):
            handleScreenCaptureCommit(
                requestID: requestID,
                captureID: captureID,
                cropRect: cropRect,
                annotations: annotations,
                action: action,
                targetBundleID: targetBundleID,
                session: session
            )
        case let .screenCaptureCancel(captureID):
            if activeCapture?.captureID == captureID && activeCapture?.sessionID == session.id {
                clearActiveCapture()
            }
        case let .approvalResponse(requestID, approved, authenticatedWithBiometrics, message):
            guard let pending = pendingApproval,
                  pending.requestID == requestID,
                  pending.sessionID == session.id else {
                return
            }
            if ContinuousClock.now >= pending.deadline {
                let expired = failPendingApproval(statusMessage: "等待 iPhone 确认超时", notifyClient: true)
                if let expired { expired.completion?(false, false, expired.message) }
                return
            }
            pending.timeoutTask.cancel()
            pendingApproval = nil
            pendingApprovalRequestID = nil
            if approved && pending.requireBiometric && !authenticatedWithBiometrics {
                let failure = "此操作必须通过面容/触控 ID 确认"
                lastApprovalStatus = "验证未通过：\(failure)"
                pending.completion?(false, false, failure)
                return
            }
            if approved {
                lastApprovalStatus = authenticatedWithBiometrics ? "已通过 iPhone 面容/触控确认" : "已通过 iPhone 确认"
            } else {
                lastApprovalStatus = message.flatMap { $0.isEmpty ? nil : "已拒绝：\($0)" } ?? "已被 iPhone 拒绝"
            }
            pending.completion?(approved, authenticatedWithBiometrics, message)
        case let .mouseButton(_, isDown):
            if isDown {
                isMouseButtonHeld = true
                renewHeldButtonLease(for: session.id)
            } else {
                isMouseButtonHeld = false
                heldButtonLeaseTask?.cancel()
                heldButtonLeaseTask = nil
            }
            enqueue(command)
        case .pointerDelta:
            if isMouseButtonHeld {
                renewHeldButtonLease(for: session.id)
            }
            enqueue(command)
        case .focusCodexComposer, .smartAction, .sleepDisplay, .sleepMac:
            if command == .sleepDisplay || command == .sleepMac {
                guard pendingApproval == nil else { return }
            }
            let executor = executor
            let sessionID = session.id
            commandScheduler { [weak self] in
                let result = executor.execute(command)
                guard !result.ok else { return }
                Task { @MainActor [weak self] in
                    guard let self, let target = self.sessions[sessionID],
                          case .authorized = target.authState else { return }
                    let failure: PadCommand = command == .focusCodexComposer
                        ? .composerFocusFailed
                        : .smartActionFailed(message: result.message ?? "无法操作当前弹窗。")
                    self.send(failure, to: target)
                }
            }
        case let .pasteFile(requestID, chunk):
            if chunk.offset == 0 { session.incomingFile = nil }
            guard PadFileChunk.validName(chunk.name), !chunk.target.isEmpty,
                  (1...PadFileChunk.maxBytes).contains(chunk.total),
                  (0..<chunk.total).contains(chunk.offset),
                  chunk.data.count == min(PadFileChunk.chunkBytes, chunk.total - chunk.offset),
                  chunk.offset == 0 || (session.incomingFile?.transferID == chunk.transferID &&
                      session.incomingFile?.data.count == chunk.offset &&
                      session.incomingFile?.total == chunk.total &&
                      session.incomingFile?.name == chunk.name &&
                      session.incomingFile?.target == chunk.target) else {
                session.incomingFile = nil
                send(.pasteResult(requestID: requestID, ok: false, message: "文件传输无效，请重新选择"), to: session)
                return
            }
            if chunk.offset == 0 { session.incomingFile = chunk }
            else { session.incomingFile?.data.append(chunk.data) }
            guard let file = session.incomingFile, file.data.count == file.total else {
                send(.pasteResult(requestID: requestID, ok: true, message: nil), to: session)
                return
            }
            session.incomingFile = nil
            executePaste(.pasteFile(requestID: requestID, chunk: file), requestID: requestID, on: session)
        case let .pasteText(requestID, _, _), let .pasteImage(requestID, _, _):
            executePaste(command, requestID: requestID, on: session)
        default:
            enqueue(command)
        }
    }

    private func executePaste(_ command: PadCommand, requestID: String, on session: ClientSession) {
        let executor = executor
        let sessionID = session.id
        commandScheduler { [weak self] in
            let result = executor.execute(command)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !result.ok || !result.restoredClipboard {
                    self.lastError = result.message
                }
                guard let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .pasteResult(requestID: requestID, ok: result.ok, message: result.message),
                    to: target
                )
            }
        }
    }

    func enqueue(_ command: PadCommand) {
        let executor = executor
        commandScheduler {
            executor.execute(command)
        }
    }

    func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            isRunning = true
            retrySeconds = 1
            listeningPort = listener?.port?.rawValue
            isPeerToPeerAdvertising = listenerUsesPeerToPeer
            lastError = nil
        case let .waiting(error):
            isRunning = false
            listeningPort = nil
            isPeerToPeerAdvertising = false
            lastError = error.localizedDescription
        case let .failed(error):
            retryListener(after: error)
        case .cancelled:
            isRunning = false
            listeningPort = nil
            isPeerToPeerAdvertising = false
        default:
            break
        }
    }

    func encodeFrame(_ command: PadCommand, for session: ClientSession) -> Data? {
        if session.controlChannel != nil {
            return try? session.controlChannel!.sealFrame(command)
        }
        return try? PadFrameCodec.encode(command)
    }

    func send(_ command: PadCommand, to session: ClientSession) {
        guard let frame = encodeFrame(command, for: session) else { return }
        session.transport.send(frame) { _ in }
    }

    private struct CancelledApproval {
        let message: String
        let completion: (@MainActor (Bool, Bool, String?) -> Void)?
    }

    @discardableResult
    private func failPendingApproval(statusMessage: String, notifyClient: Bool = true) -> CancelledApproval? {
        guard let pending = pendingApproval else { return nil }
        pending.timeoutTask.cancel()
        pendingApproval = nil
        pendingApprovalRequestID = nil
        lastApprovalStatus = statusMessage
        if notifyClient, let target = sessions[pending.sessionID], case .authorized = target.authState {
            send(.approvalCancelled(requestID: pending.requestID, reason: statusMessage), to: target)
        }
        return CancelledApproval(message: statusMessage, completion: pending.completion)
    }

    func renewHeldButtonLease(for sessionID: UUID) {
        let delay = heldButtonLeaseDuration
        heldButtonLeaseTask?.cancel()
        heldButtonLeaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.authorizedSessionID == sessionID, self.isMouseButtonHeld else {
                return
            }
            self.isMouseButtonHeld = false
            self.heldButtonLeaseTask = nil
            self.releaseTransientInputState()
        }
    }

    func cancelHeldButtonLeases() {
        heldButtonLeaseTask?.cancel()
        heldButtonLeaseTask = nil
        isMouseButtonHeld = false
        liveViewHeldButtonLeaseTask?.cancel()
        liveViewHeldButtonLeaseTask = nil
        isLiveViewMouseButtonHeld = false
    }

    func releaseTransientInputState() {
        let executor = executor
        commandScheduler {
            executor.releaseTransientInputState()
        }
    }

    private func closeSession(_ session: ClientSession, afterSending command: PadCommand) {
        sessions.removeValue(forKey: session.id)
        sessionTransports.removeValue(forKey: session.id)
        var cancelled: CancelledApproval?
        if authorizedSessionID == session.id {
            authorizedSessionID = nil
            connectedDeviceName = nil
            connectedClientID = nil
            isControlChannelEncrypted = false
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: session.id)
            clearActiveLiveView(for: session.id, notifyClient: false)
            cancelHeldButtonLeases()
            releaseTransientInputState()
        }
        if pendingDevice?.id == session.id {
            pendingDevice = nil
        }
        let transport = session.transport
        guard let frame = encodeFrame(command, for: session) else {
            transport.close()
            cancelled?.completion?(false, false, cancelled?.message)
            return
        }
        transport.send(frame) { _ in
            transport.close()
        }
        cancelled?.completion?(false, false, cancelled?.message)
    }

    private func removeAndCloseSession(_ sessionID: UUID) {
        guard let session = sessions.removeValue(forKey: sessionID) else { return }
        sessionTransports.removeValue(forKey: sessionID)
        var cancelled: CancelledApproval?
        if authorizedSessionID == sessionID {
            authorizedSessionID = nil
            connectedDeviceName = nil
            connectedClientID = nil
            isControlChannelEncrypted = false
            linkInfo = nil
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: sessionID)
            cancelHeldButtonLeases()
            releaseTransientInputState()
            updateListenerPeerToPeerPolicy()
        }
        if pendingDevice?.id == sessionID {
            pendingDevice = nil
        }
        session.transport.close()
        cancelled?.completion?(false, false, cancelled?.message)
    }

    private static func loadTrustedDevices(from defaults: UserDefaults) -> [PadTrustedDevice] {
        guard let data = defaults.data(forKey: trustedDevicesKey),
              let devices = try? JSONDecoder().decode([PadTrustedDevice].self, from: data) else {
            return []
        }
        return devices
    }

    private func saveTrustedDevices() {
        guard let data = try? JSONEncoder().encode(trustedDevices) else { return }
        defaults.set(data, forKey: Self.trustedDevicesKey)
    }
}
#endif
