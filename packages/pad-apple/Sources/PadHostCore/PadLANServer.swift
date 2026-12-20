#if os(macOS)
import AppKit
import Foundation
import Network
import Observation
import PadProtocol
import PadReminderTransport

/// Persisted record of a client device explicitly approved on this Mac.
public struct PadTrustedDevice: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public let pairedAt: Date

    public init(id: String, name: String, pairedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.pairedAt = pairedAt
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
    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void)
    func close()
}

private final class NWPadHostSessionTransport: PadHostSessionTransport, @unchecked Sendable {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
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

    public private(set) var bluetoothReminder: BluetoothReminderHost?
    @ObservationIgnored private var reminderTimeout: Task<Void, Never>?

    public func approveReminder(service: UUID) {
        guard let host = bluetoothReminder, host.link.service == service,
              connectedClientID == host.owner, trustedDevices.contains(where: { $0.id == host.owner }) else { return }
        reminderTimeout?.cancel()
        host.start()
    }

    public func stopReminder() {
        reminderTimeout?.cancel()
        reminderTimeout = nil
        guard let host = bluetoothReminder else { return }
        bluetoothReminder = nil
        host.stop()
        if let id = authorizedSessionID, let session = sessions[id], connectedClientID == host.owner {
            send(.reminderStop(service: host.link.service), to: session)
        }
    }

    private func requestReminder(request: UUID, key: Data, session: ClientSession) {
        guard case let .authorized(owner, name) = session.authState, key.count == 32 else { return }
        let pairing = ReminderPairing()
        let service = UUID()
        guard let link = try? pairing.link(service: service, peer: key) else { return }
        if let previous = bluetoothReminder {
            guard previous.owner == owner else { return }
            stopReminder()
        }
        let host = BluetoothReminderHost(owner: owner, device: name, link: link) { [weak self] in
            guard let self else { return false }
            return self.bluetoothReminder?.link.service == service && self.pendingApproval == nil
                && self.trustedDevices.contains { $0.id == owner }
        }
        host.onDisable = { [weak self] in self?.stopReminder() }
        bluetoothReminder = host
        send(.reminderOffer(request: request, service: service, publicKey: pairing.publicKey), to: session)
        reminderTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            if self?.bluetoothReminder?.link.service == service { self?.stopReminder() }
        }
    }

    public private(set) var isRunning = false
    public private(set) var listeningPort: UInt16?
    public private(set) var connectedDeviceName: String?
    public private(set) var connectedClientID: String?
    public private(set) var lastCommandSummary = "等待连接"
    public private(set) var frontmostAppName = "未知"
    public private(set) var lastError: String?
    public private(set) var lastApprovalStatus: String?
    public private(set) var pendingApprovalRequestID: String?
    public private(set) var isLiveViewActive = false
    public private(set) var liveViewTargetTitle: String?
    public private(set) var isFocusNavActive = false
    public private(set) var focusNavCurrentTitle: String?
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

    private enum SessionAuthState: Equatable {
        case awaitingHello
        case pendingApproval(clientID: String, clientName: String)
        case authorized(clientID: String, clientName: String)
    }

    private final class ClientSession {
        let id: UUID
        let transport: any PadHostSessionTransport
        var incomingFile: PadFileChunk?
        var frameBuffer = PadFrameBuffer()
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

    @ObservationIgnored private let executor: any PadCommandExecutor
    @ObservationIgnored private let screenCaptureProvider: any PadScreenCaptureProviding
    @ObservationIgnored private let liveViewProvider: any PadLiveViewProviding
    @ObservationIgnored private let focusNavProvider: any PadFocusNavigationProviding
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let hostNameProvider: @Sendable () -> String
    @ObservationIgnored private let commandScheduler: @Sendable (@escaping @Sendable () -> Void) -> Void
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "fun.yunle.pad.server", qos: .userInteractive)
    @ObservationIgnored private let executorQueue = DispatchQueue(label: "fun.yunle.pad.injector", qos: .userInteractive)
    @ObservationIgnored private var motionListener: MotionListener?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var listenerRetry: Task<Void, Never>?
    @ObservationIgnored private var retrySeconds = 1
    private struct PendingApproval {
        let requestID: String
        let sessionID: UUID
        let requireBiometric: Bool
        let deadline: ContinuousClock.Instant
        let timeoutTask: Task<Void, Never>
        let completion: (@MainActor (Bool, Bool, String?) -> Void)?
    }

    private struct ActiveCapture {
        let captureID: String
        let sessionID: UUID
        let fullImage: CGImage
        let expiryTask: Task<Void, Never>
    }

    private final class CGImageBox: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private struct ActiveLiveView {
        let streamID: String
        let sessionID: UUID
        let session: any PadLiveViewHostSession
    }

    @ObservationIgnored private var sessions: [UUID: ClientSession] = [:]
    @ObservationIgnored private var sessionTransports: [UUID: any PadHostSessionTransport] = [:]
    @ObservationIgnored private var activeCapture: ActiveCapture?
    @ObservationIgnored private var activeLiveView: ActiveLiveView?
    @ObservationIgnored private var focusNavSessionID: UUID?
    @ObservationIgnored private var liveViewGeneration: UInt64 = 0
    @ObservationIgnored private var pendingLiveViewStartTask: Task<Void, Never>?
    @ObservationIgnored private var pendingLiveViewStartSessionID: UUID?
    @ObservationIgnored private var isLiveViewMouseButtonHeld = false
    @ObservationIgnored private var voiceMonitor: Task<Void, Never>?
    @ObservationIgnored private var voiceInputActive: Bool?
    @ObservationIgnored private var authorizedSessionID: UUID? {
        didSet {
            if oldValue != authorizedSessionID {
                if oldValue != nil { cancelMicrophoneSetup() }
                finishMicrophone(notify: false)
                monitorVoiceInput(for: authorizedSessionID)
                motionListener?.stop()
                motionListener = nil
                clearActiveLiveView(notifyClient: false)
                stopFocusNavigation(notifyClient: false)
            }
        }
    }
    @ObservationIgnored private var pendingApproval: PendingApproval?
    @ObservationIgnored private var heldButtonLeaseTask: Task<Void, Never>?
    @ObservationIgnored private var isMouseButtonHeld = false
    @ObservationIgnored nonisolated(unsafe) private var appObserver: NSObjectProtocol?
    @ObservationIgnored private var frontmostBundleID: String?
    @ObservationIgnored private var recentAppBundleIDs: [String] = []
    @ObservationIgnored private var appIconCache: [String: Data] = [:]
    @ObservationIgnored private let runningAppsProvider: (@MainActor () -> [PadRunningApp])?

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
        self.hostNameProvider = { Host.current().localizedName ?? "Mac" }
        self.runningAppsProvider = nil
        let queue = self.executorQueue
        self.commandScheduler = { work in queue.async(execute: work) }
        self.trustedDevices = Self.loadTrustedDevices(from: defaults)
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
        self.hostNameProvider = hostNameProvider
        self.runningAppsProvider = runningAppsProvider
        let queue = self.executorQueue
        self.commandScheduler = commandScheduler ?? { work in queue.async(execute: work) }
        self.trustedDevices = Self.loadTrustedDevices(from: defaults)
        if observeWorkspace {
            updateFrontmostApp()
            observeFrontmostApp()
        }
    }

    deinit {
        if let appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
        }
        listenerRetry?.cancel()
        listener?.cancel()
        for transport in sessionTransports.values {
            transport.close()
        }
    }

    public func start() {
        guard listener == nil else { return }
        listenerRetry?.cancel()
        listenerRetry = nil
        do {
            let parameters = NWParameters.tcp
            parameters.serviceClass = .responsiveData
            parameters.includePeerToPeer = !UserDefaults.standard.bool(forKey: "yunpad.localNetworkOnly")
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            parameters.defaultProtocolStack.transportProtocol = tcpOptions

            let listener = try NWListener(using: parameters)
            listener.service = NWListener.Service(name: hostNameProvider(), type: PadServiceConstants.bonjourTCPType)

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

    // Rebuild only the listener so established sessions survive Bonjour outages.
    private func retryListener(after error: Error) {
        listener?.cancel()
        listener = nil
        isRunning = false
        listeningPort = nil
        lastError = error.localizedDescription
        let delay = retrySeconds
        retrySeconds = min(delay * 2, 30)
        listenerRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    public func stop(completion: (@MainActor () -> Void)? = nil) {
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
        pendingDevice = nil
        connectedDeviceName = nil
        connectedClientID = nil
        let cancelled = failPendingApproval(statusMessage: "服务已停止，验证已取消", notifyClient: false)
        clearActiveCapture()
        clearActiveLiveView(notifyClient: false)
        stopFocusNavigation(notifyClient: false)
        heldButtonLeaseTask?.cancel()
        heldButtonLeaseTask = nil
        isMouseButtonHeld = false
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

    public func triggerLocal(_ command: PadCommand) {
        enqueue(command)
        lastCommandSummary = "本地测试: \(command.summary)"
    }

    public func approvePendingDevice() {
        guard let pending = pendingDevice, let session = sessions[pending.id] else {
            pendingDevice = nil
            return
        }

        let now = Date()
        if let index = trustedDevices.firstIndex(where: { $0.id == pending.clientID }) {
            trustedDevices[index].name = pending.name
        } else {
            trustedDevices.append(PadTrustedDevice(id: pending.clientID, name: pending.name, pairedAt: now))
        }
        saveTrustedDevices()

        pendingDevice = nil
        promoteSessionToAuthorized(session, clientID: pending.clientID, clientName: pending.name)
    }

    public func rejectPendingDevice() {
        guard let pending = pendingDevice else { return }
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
        do {
            let commands = try session.frameBuffer.append(data)
            var index = commands.startIndex
            while index < commands.endIndex {
                var command = commands[index]
                index += 1
                // Only fold already buffered, authorized motion. Never wait for another packet
                // or cross an axis reversal, click, scroll, or other command boundary.
                if case .authorized = session.authState,
                   case .pointerDelta(var x, var y) = command {
                    while index < commands.endIndex,
                          case let .pointerDelta(dx, dy) = commands[index],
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
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: sessionID)
            heldButtonLeaseTask?.cancel()
            heldButtonLeaseTask = nil
            isMouseButtonHeld = false
            releaseTransientInputState()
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

        if case let .hello(clientID, clientName, protocolVersion, motionV1) = command {
            guard case .awaitingHello = session.authState else {
                removeAndCloseSession(sessionID)
                return
            }
            session.supportsMotion = motionV1 == true
            handleHello(
                clientID: clientID,
                clientName: clientName,
                protocolVersion: protocolVersion,
                on: session
            )
            return
        }

        switch session.authState {
        case .awaitingHello:
            lastError = "未完成握手前收到指令，已断开"
            removeAndCloseSession(sessionID)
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
        let transport = NWPadHostSessionTransport(connection: connection)
        guard registerSession(id: sessionID, transport: transport) else {
            return
        }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor [weak self] in
                guard let self, let connection else { return }
                switch state {
                case .ready:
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

        if let index = trustedDevices.firstIndex(where: { $0.id == normalizedClientID }) {
            if trustedDevices[index].name != displayName {
                trustedDevices[index].name = displayName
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

    private func promoteSessionToAuthorized(_ session: ClientSession, clientID: String, clientName: String) {
        if let previousID = authorizedSessionID, previousID != session.id {
            removeAndCloseSession(previousID)
        }
        if let host = bluetoothReminder, host.owner != clientID { stopReminder() }
        session.authState = .authorized(clientID: clientID, clientName: clientName)
        authorizedSessionID = session.id
        connectedDeviceName = clientName
        connectedClientID = clientID

        send(
            .helloAck(
                accepted: true,
                status: .authorized,
                hostName: hostNameProvider(),
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: nil
            ),
            to: session
        )
        pushHostState()
        guard session.supportsMotion else { return }
        let id = session.id
        motionListener = try? MotionListener(queue: networkQueue) { [weak self] port, key in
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

    private func readSelection(_ request: UUID, session: ClientSession) {
        guard !session.readingSelection, !session.changingThread,
              frontmostBundleID == PadAppProfile.codexBundleID,
              ContinuousClock.now >= session.nextSelectionRead else { return }
        session.nextSelectionRead = .now + .milliseconds(650)
        session.readingSelection = true
        Task { [weak self, weak session] in
            let signal = await Task.detached(priority: .utility) { CodexSelection.read() }.value
            guard let self, let session else { return }
            defer { session.readingSelection = false }
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                  case .authorized = session.authState, self.frontmostBundleID == PadAppProfile.codexBundleID else { return }
            if let signal, session.codexCatalog.resolve(signal) == nil, !session.listingThreads,
               session.lastLookup != signal || ContinuousClock.now >= session.nextLookup {
                session.lastLookup = signal
                session.nextLookup = .now + .seconds(30)
                let page = await Task.detached(priority: .utility) {
                    let id: UUID? = if case let .id(id) = signal { id } else { nil }
                    return try? CodexThreads.list(cursor: nil, threadID: id)
                }.value
                guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                      case .authorized = session.authState,
                      self.frontmostBundleID == PadAppProfile.codexBundleID else { return }
                if let page { session.codexCatalog.indexSelection(page) }
            }
            let row = signal.flatMap { session.codexCatalog.resolve($0) }
            self.send(.codexSelection(request: request, thread: row), to: session)
        }
    }

    private func listThreads(request: UUID, more: Bool, project: UUID?, session: ClientSession) {
        let directory = project.flatMap { session.codexCatalog.directory(for: $0) }
        let cursor = more ? session.codexCatalog.nextCursor(for: project) : nil
        let busy = project == nil ? session.listingThreads : session.listingProject
        guard !busy, project == nil || directory != nil, !more || cursor != nil else {
            send(.codexPage(request: request, threads: [], hasMore: false,
                            error: "列表正在更新或已过期，请稍后刷新。"), to: session)
            return
        }
        if project == nil { session.listingThreads = true } else { session.listingProject = true }
        Task { [weak self, weak session] in
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.list(cursor: cursor, directory: directory)
            }.result
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            if project == nil { session.listingThreads = false } else { session.listingProject = false }
            switch result {
            case .success(let page):
                let threads: [PadCodexThread]
                if let project {
                    threads = session.codexCatalog.consumeProject(page, project: project, more: more)
                } else {
                    threads = session.codexCatalog.consume(page, more: more)
                }
                self.send(.codexPage(request: request, threads: threads,
                                     hasMore: session.codexCatalog.nextCursor(for: project) != nil, error: nil), to: session)
            case .failure(let error):
                let failure = error as? CodexThreads.Failure ?? .unavailable
                self.send(.codexPage(request: request, threads: [], hasMore: false,
                                     error: failure.localizedDescription), to: session)
            }
        }
    }

    private func archiveThread(request: UUID, thread: UUID, session: ClientSession) {
        guard !session.changingThread, session.codexCatalog.resolve(.id(thread)) != nil else {
            send(.codexArchived(request: request, error: CodexThreads.Failure.invalid.localizedDescription), to: session)
            return
        }
        session.changingThread = true
        Task { [weak self, weak session] in
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.archive(thread)
            }.result
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                  case .authorized = session.authState else { return }
            session.changingThread = false
            let message: String?
            switch result {
            case .success:
                session.codexCatalog.markArchived(thread)
                message = nil
            case .failure:
                message = "无法确认归档结果，请刷新会话列表并检查 Mac 上的 Codex CLI。"
            }
            self.send(.codexArchived(request: request, error: message), to: session)
        }
    }

    private func openThread(request: UUID, thread: UUID, session: ClientSession) {
        guard !session.changingThread, let link = session.codexCatalog.link(for: thread) else {
            send(.codexOpened(request: request, error: CodexThreads.Failure.invalid.localizedDescription), to: session)
            return
        }
        session.changingThread = true
        Task { [weak self, weak session] in
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            var message: String?
            do { try await CodexThreads.open(link) }
            catch { message = "无法打开会话，请检查 Mac 上的 Codex 桌面版。" }
            session.changingThread = false
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session else { return }
            self.send(.codexOpened(request: request, error: message), to: session)
        }
    }

    private var setupRoute: (any MicrophoneRoute)?
    @ObservationIgnored private var setupTimer: Task<Void, Never>?
    public var configuringMicrophone: Bool { setupRoute != nil }
    public private(set) var microphoneSetupError: String?

    /// Publish silence for device selection without requesting audio from the phone.
    public func prepareMicrophoneSetup() {
        guard !configuringMicrophone else { return }
        guard microphone == nil, retiringMic == nil else {
            microphoneSetupError = "请先结束手机收音。"
            return
        }
        let route = makeMicrophoneRoute()
        microphoneSetupError = route.prepare()
        guard microphoneSetupError == nil else {
            route.close()
            return
        }
        setupRoute = route
        setupTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.cancelMicrophoneSetup()
        }
    }

    public func cancelMicrophoneSetup() {
        setupTimer?.cancel()
        setupTimer = nil
        setupRoute?.close()
        setupRoute = nil
        microphoneSetupError = nil
    }

    @ObservationIgnored private var microphone: PhoneMicrophone?
    @ObservationIgnored private var microphoneWatchdog: Task<Void, Never>?
    @ObservationIgnored var makeMicrophoneRoute: () -> any MicrophoneRoute = { NativeTapRoute() }
    @ObservationIgnored private var retiringMic: PhoneMicrophone?
    private static let voiceKey = PadCommand.keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)

    private func finishMicrophone(error: String? = nil, notify: Bool = true, ended: Bool = false) {
        guard let mic = microphone else { return }
        microphone = nil
        microphoneWatchdog?.cancel()
        if notify, let id = authorizedSessionID, let session = sessions[id] {
            send(.microphoneStop(id: mic.id, error: error), to: session)
        }
        if mic.triggered && !ended {
            enqueue(Self.voiceKey)
        }
        // Give WeType time to release its input before removing the aggregate.
        if mic.triggered && notify && !ended {
            retiringMic = mic
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard self?.retiringMic === mic else { return }
                mic.route.close()
                self?.retiringMic = nil
            }
        } else {
            mic.route.close()
        }
    }

    private func beginMicrophone(id: UUID, peer: Data, on session: ClientSession) {
        guard microphone == nil, retiringMic == nil, voiceInputActive != true,
              let mic = try? PhoneMicrophone(id: id, peer: peer, route: setupRoute ?? makeMicrophoneRoute()) else {
            send(.microphoneStop(id: id, error: "请先结束当前听写，稍后重试。"), to: session)
            return
        }
        microphone = mic
        if setupRoute != nil {
            setupRoute = nil
            cancelMicrophoneSetup()
        } else if let error = mic.route.prepare() {
            finishMicrophone(error: error)
            return
        }
        send(.microphoneReady(id: id, publicKey: mic.wire.publicKey), to: session)
        microphoneWatchdog = Task { [weak self, weak mic] in
            let deadline = ContinuousClock.now + .seconds(300)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let mic, self.microphone === mic else { return }
                if mic.readerTimedOut(at: .now) {
                    self.finishMicrophone(error: "未接通云板麦克风。请在 Mac 云板菜单点「配置 iPhone 麦克风」，检查微信输入法的设备选择和仅系统录音权限。", ended: self.voiceInputActive != true)
                    return
                }
                if ContinuousClock.now > deadline {
                    self.finishMicrophone(error: "本次收音已达 5 分钟，请重新开始。")
                    return
                }
                if mic.lastPacket.duration(to: .now) > .seconds(5) {
                    self.finishMicrophone(error: "iPhone 麦克风已超时，请重新开始。")
                    return
                }
            }
        }
    }

    private func handleAuthorizedCommand(_ command: PadCommand, on session: ClientSession) {
        // A plain F6 uses the Mac microphone. Remove any silent setup device first.
        if command == Self.voiceKey {
            if microphone != nil {
                finishMicrophone()
                return
            }
            cancelMicrophoneSetup()
            retiringMic?.route.close()
            retiringMic = nil
        }
        switch command {
        case let .ping(id):
            send(.pong(id: id), to: session)
        case .pong:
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
                enqueue(Self.voiceKey)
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
        case .focusCodexComposer, .smartAction:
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

    private func enqueue(_ command: PadCommand) {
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
            lastError = nil
        case let .failed(error):
            retryListener(after: error)
        case .cancelled:
            isRunning = false
            listeningPort = nil
        default:
            break
        }
    }

    private func send(_ command: PadCommand, to session: ClientSession) {
        guard let frame = try? PadFrameCodec.encode(command) else { return }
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

    private func renewHeldButtonLease(for sessionID: UUID) {
        heldButtonLeaseTask?.cancel()
        heldButtonLeaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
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

    private func releaseTransientInputState() {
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
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: session.id)
            clearActiveLiveView(for: session.id, notifyClient: false)
            heldButtonLeaseTask?.cancel()
            heldButtonLeaseTask = nil
            isMouseButtonHeld = false
            releaseTransientInputState()
        }
        if pendingDevice?.id == session.id {
            pendingDevice = nil
        }
        let transport = session.transport
        guard let frame = try? PadFrameCodec.encode(command) else {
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
            cancelled = failPendingApproval(statusMessage: "iPhone 已断开，验证已取消", notifyClient: false)
            clearActiveCapture(for: sessionID)
            heldButtonLeaseTask?.cancel()
            heldButtonLeaseTask = nil
            isMouseButtonHeld = false
            releaseTransientInputState()
        }
        if pendingDevice?.id == sessionID {
            pendingDevice = nil
        }
        session.transport.close()
        cancelled?.completion?(false, false, cancelled?.message)
    }

    private func observeFrontmostApp() {
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateFrontmostApp()
                self?.pushHostState()
            }
        }
    }

    // Render a fixed-size thumbnail instead of transmitting the full app icon.
    static func thumbnail(_ image: NSImage) -> Data? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48), from: .zero, operation: .copy, fraction: 1)
        return bitmap.representation(using: .png, properties: [:])
    }

    @ObservationIgnored private var frontmostIcon: NSImage?

    static func prepareRunningApps(
        _ raw: [PadRunningApp],
        frontmostBundleID: String?,
        recentBundleIDs: [String],
        maxApps: Int = 64,
        maxIconBytesPerApp: Int = 16_384,
        maxTotalIconBytes: Int = 384 * 1024
    ) -> [PadRunningApp] {
        let normalizedFrontmost = frontmostBundleID.flatMap { id -> String? in
            let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return key.isEmpty ? nil : key
        }

        var recentRank: [String: Int] = [:]
        for (index, id) in recentBundleIDs.enumerated() {
            let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, recentRank[key] == nil else { continue }
            recentRank[key] = index
        }

        var deduplicated: [String: PadRunningApp] = [:]
        for entry in raw {
            let bundleID = entry.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else { continue }
            let key = bundleID.lowercased()
            let trimmedName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmedName.isEmpty ? bundleID : trimmedName
            let isFrontmost: Bool
            if let normalizedFrontmost {
                isFrontmost = (key == normalizedFrontmost)
            } else {
                isFrontmost = entry.isFrontmost
            }
            let normalized = PadRunningApp(
                bundleIdentifier: bundleID,
                name: name,
                isFrontmost: isFrontmost,
                isHidden: entry.isHidden,
                iconPNG: entry.iconPNG
            )
            if let existing = deduplicated[key] {
                let preferNew = (!existing.isFrontmost && normalized.isFrontmost)
                    || (existing.isFrontmost == normalized.isFrontmost && existing.isHidden && !normalized.isHidden)
                if preferNew {
                    deduplicated[key] = normalized
                }
            } else {
                deduplicated[key] = normalized
            }
        }

        let sorted = deduplicated.values.sorted { lhs, rhs in
            if lhs.isFrontmost != rhs.isFrontmost {
                return lhs.isFrontmost
            }
            let lhsRank = recentRank[lhs.bundleIdentifier.lowercased()]
            let rhsRank = recentRank[rhs.bundleIdentifier.lowercased()]
            switch (lhsRank, rhsRank) {
            case let (l?, r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if nameOrder != .orderedSame {
                    return nameOrder == .orderedAscending
                }
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
        }

        var totalIconBytes = 0
        var result: [PadRunningApp] = []
        result.reserveCapacity(min(sorted.count, maxApps))
        for item in sorted.prefix(max(0, maxApps)) {
            let icon: Data?
            if let data = item.iconPNG,
               !data.isEmpty,
               data.count <= maxIconBytesPerApp,
               totalIconBytes + data.count <= maxTotalIconBytes {
                icon = data
                totalIconBytes += data.count
            } else {
                icon = nil
            }
            result.append(
                PadRunningApp(
                    bundleIdentifier: item.bundleIdentifier,
                    name: item.name,
                    isFrontmost: item.isFrontmost,
                    isHidden: item.isHidden,
                    iconPNG: icon
                )
            )
        }
        return result
    }

    private func collectWorkspaceRunningApps() -> [PadRunningApp] {
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        let activeApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }
        var activeKeys = Set<String>()
        var raw: [PadRunningApp] = []
        raw.reserveCapacity(activeApps.count)

        for app in activeApps {
            guard let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundleID.isEmpty else { continue }
            let key = bundleID.lowercased()
            if let ownBundleID, key == ownBundleID { continue }
            activeKeys.insert(key)

            let cachedIcon: Data?
            if let existing = appIconCache[key] {
                cachedIcon = existing
            } else if let icon = app.icon, let png = Self.thumbnail(icon) {
                appIconCache[key] = png
                cachedIcon = png
            } else {
                cachedIcon = nil
            }

            raw.append(
                PadRunningApp(
                    bundleIdentifier: bundleID,
                    name: app.localizedName ?? bundleID,
                    isFrontmost: app.isActive,
                    isHidden: app.isHidden,
                    iconPNG: cachedIcon
                )
            )
        }

        if appIconCache.count > 64 {
            appIconCache = appIconCache.filter { activeKeys.contains($0.key) }
        }
        return raw
    }

    private func updateFrontmostApp() {
        let app = NSWorkspace.shared.frontmostApplication
        frontmostAppName = app?.localizedName ?? "桌面"
        frontmostBundleID = app?.bundleIdentifier
        frontmostIcon = app?.icon
        if let bundleID = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty {
            let key = bundleID.lowercased()
            recentAppBundleIDs.removeAll { $0.lowercased() == key }
            recentAppBundleIDs.insert(bundleID, at: 0)
            if recentAppBundleIDs.count > 64 {
                recentAppBundleIDs.removeLast(recentAppBundleIDs.count - 64)
            }
        }
        if let active = activeLiveView {
            let liveSession = active.session
            Task {
                await liveSession.notifyFrontmostAppChanged()
            }
        }
        if focusNavSessionID != nil {
            focusNavProvider.notifyFrontmostAppChanged()
        }
    }

    private func monitorVoiceInput(for sessionID: UUID?) {
        voiceMonitor?.cancel()
        voiceInputActive = nil
        guard let sessionID, #available(macOS 14.2, *) else { return }
        voiceMonitor = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled, self != nil {
                let active = WeTypeInput.isActive()
                await self?.updateVoiceInput(active, for: sessionID)
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    private func updateVoiceInput(_ active: Bool?, for sessionID: UUID) {
        guard authorizedSessionID == sessionID, active != voiceInputActive else { return }
        if voiceInputActive == true, active == false, microphone?.triggered == true {
            finishMicrophone(ended: true)
        }
        voiceInputActive = active
        pushHostState()
    }

    private func pushHostState() {
        guard let authorizedSessionID, let session = sessions[authorizedSessionID] else { return }
        let command = PadCommand.hostState(
            hostName: hostNameProvider(),
            appName: frontmostAppName,
            bundleIdentifier: frontmostBundleID,
            iconPNG: frontmostIcon.flatMap(Self.thumbnail),
            extendedKeys: true,
            mediaKeys: true,
            imagePaste: true,
            screenCapture: true,
            liveView: true,
            bracketKeys: true,
            composerFocus: true,
            voiceInputActive: voiceInputActive,
            appSwitcher: true, codexThreads: true, phoneMicrophone: true, codexSelection: true,
            focusNavigation: true, filePaste: true, codexArchive: true, smartAction: true, dialogPrompts: true, bluetoothReminders: true
        )
        send(command, to: session)
    }

    // MARK: - On-Demand Focus Navigation

    /// Stops active accessibility focus navigation (e.g. from the Mac menu bar) and notifies the client.
    public func stopFocusNavigation() {
        stopFocusNavigation(notifyClient: true)
    }

    private func startFocusNavigation(for session: ClientSession) {
        let sessionID = session.id
        focusNavSessionID = sessionID
        isFocusNavActive = true
        focusNavCurrentTitle = nil
        focusNavProvider.start { [weak self] state in
            guard let self,
                  self.focusNavSessionID == sessionID,
                  self.authorizedSessionID == sessionID,
                  let target = self.sessions[sessionID],
                  case .authorized = target.authState else {
                return
            }
            if let current = state.current {
                self.focusNavCurrentTitle = "\(current.role.displayName) · \(current.title)"
            } else {
                self.focusNavCurrentTitle = state.appName
            }
            self.send(.focusNavState(state), to: target)
        }
    }

    private func stopFocusNavigation(notifyClient: Bool) {
        let previousSessionID = focusNavSessionID
        focusNavSessionID = nil
        focusNavCurrentTitle = nil
        if isFocusNavActive || previousSessionID != nil {
            isFocusNavActive = false
            focusNavProvider.stop()
        }
        if notifyClient,
           let previousSessionID,
           let target = sessions[previousSessionID],
           case .authorized = target.authState {
            send(
                .focusNavState(PadFocusNavState(status: .inactive, message: "Mac 端已停止焦点导航")),
                to: target
            )
        }
    }

    // MARK: - On-Demand Live View

    /// Stops any active live-view stream (e.g. triggered from the Mac menu bar) and notifies the client.
    public func stopLiveView() {
        clearActiveLiveView(notifyClient: true)
    }

    private func clearActiveLiveView(for sessionID: UUID? = nil, notifyClient: Bool) {
        if sessionID == nil || pendingLiveViewStartSessionID == sessionID {
            liveViewGeneration &+= 1
            pendingLiveViewStartTask?.cancel()
            pendingLiveViewStartTask = nil
            pendingLiveViewStartSessionID = nil
        }

        let current = activeLiveView
        let belongsToSession = current != nil && (sessionID == nil || current?.sessionID == sessionID)

        if isLiveViewMouseButtonHeld && (sessionID == nil || belongsToSession) {
            isLiveViewMouseButtonHeld = false
            releaseTransientInputState()
        }

        guard let current, belongsToSession else {
            if sessionID == nil, (isLiveViewActive || liveViewTargetTitle != nil) {
                isLiveViewActive = false
                liveViewTargetTitle = nil
            }
            return
        }
        activeLiveView = nil
        isLiveViewActive = false
        liveViewTargetTitle = nil
        let snapshot = current.session.currentSnapshot
        current.session.stop()
        if notifyClient,
           let target = sessions[current.sessionID],
           case .authorized = target.authState {
            let stoppedMeta = PadLiveViewMetadata(
                streamID: snapshot.metadata.streamID,
                target: snapshot.metadata.target,
                resolvedTitle: snapshot.metadata.resolvedTitle,
                resolvedBundleID: snapshot.metadata.resolvedBundleID,
                resolvedWindowID: snapshot.metadata.resolvedWindowID,
                resolvedDisplayID: snapshot.metadata.resolvedDisplayID,
                sourcePixelWidth: snapshot.metadata.sourcePixelWidth,
                sourcePixelHeight: snapshot.metadata.sourcePixelHeight,
                status: .stopped,
                statusMessage: "Mac 端已停止看屏"
            )
            send(.liveViewState(metadata: stoppedMeta), to: target)
        }
    }

    private func handleLiveViewTargetsRequest(requestID: String, session: ClientSession) {
        let sessionID = session.id
        let provider = liveViewProvider
        guard provider.hasScreenCapturePermission else {
            send(
                .liveViewError(
                    requestID: requestID,
                    streamID: nil,
                    reason: .permissionDenied,
                    message: "Mac 未授予屏幕录制权限"
                ),
                to: session
            )
            return
        }
        Task { @MainActor [weak self] in
            do {
                let targets = try await provider.listTargets()
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(.liveViewTargetsResponse(requestID: requestID, targets: targets), to: target)
            } catch let error as PadLiveViewProviderError {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .liveViewError(requestID: requestID, streamID: nil, reason: error.reason, message: error.userMessage),
                    to: target
                )
            } catch {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: nil,
                        reason: .streamFailed,
                        message: "获取应用列表失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
    }

    private func handleLiveViewStart(
        requestID: String,
        config: PadLiveViewConfig,
        requestPermissionPrompt: Bool,
        session: ClientSession
    ) {
        let sessionID = session.id
        let provider = liveViewProvider
        if !provider.hasScreenCapturePermission {
            if requestPermissionPrompt {
                _ = provider.requestScreenCapturePermission()
            }
            if !provider.hasScreenCapturePermission {
                if requestPermissionPrompt {
                    onScreenCapturePermissionRequested?()
                }
                send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: nil,
                        reason: .permissionDenied,
                        message: "Mac 未授予屏幕录制权限"
                    ),
                    to: session
                )
                return
            }
        }

        clearActiveLiveView(notifyClient: false)
        let generation = liveViewGeneration
        let streamID = UUID().uuidString
        let sanitized = config.sanitized()
        pendingLiveViewStartSessionID = sessionID

        let task = Task { @MainActor [weak self] in
            do {
                let liveSession = try await provider.startLiveView(
                    streamID: streamID,
                    config: sanitized
                ) { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleLiveViewEvent(event, streamID: streamID, sessionID: sessionID)
                    }
                }

                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    liveSession.stop()
                    return
                }

                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                let snapshot = liveSession.currentSnapshot
                self.activeLiveView = ActiveLiveView(
                    streamID: streamID,
                    sessionID: sessionID,
                    session: liveSession
                )
                self.isLiveViewActive = true
                self.liveViewTargetTitle = snapshot.metadata.resolvedTitle
                self.send(
                    .liveViewOffer(
                        requestID: requestID,
                        streamID: streamID,
                        port: liveSession.port,
                        key: liveSession.key,
                        metadata: snapshot.metadata
                    ),
                    to: target
                )
            } catch let error as PadLiveViewProviderError {
                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                self.send(
                    .liveViewError(requestID: requestID, streamID: streamID, reason: error.reason, message: error.userMessage),
                    to: target
                )
            } catch {
                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                self.send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: streamID,
                        reason: .streamFailed,
                        message: "启动看屏失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
        pendingLiveViewStartTask = task
    }

    private func handleLiveViewEvent(_ event: PadLiveViewHostEvent, streamID: String, sessionID: UUID) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == sessionID else {
            return
        }
        switch event {
        case let .metadataUpdated(snapshot):
            liveViewTargetTitle = snapshot.metadata.resolvedTitle
            if let target = sessions[sessionID], case .authorized = target.authState {
                send(.liveViewState(metadata: snapshot.metadata), to: target)
            }
        case let .failed(reason, message):
            activeLiveView = nil
            isLiveViewActive = false
            liveViewTargetTitle = nil
            if isLiveViewMouseButtonHeld {
                isLiveViewMouseButtonHeld = false
                releaseTransientInputState()
            }
            if let target = sessions[sessionID], case .authorized = target.authState {
                send(.liveViewError(requestID: nil, streamID: streamID, reason: reason, message: message), to: target)
            }
        case .stopped:
            activeLiveView = nil
            isLiveViewActive = false
            liveViewTargetTitle = nil
            if isLiveViewMouseButtonHeld {
                isLiveViewMouseButtonHeld = false
                releaseTransientInputState()
            }
        }
    }

    private func handleLiveViewUpdate(streamID: String, config: PadLiveViewConfig, session: ClientSession) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id else {
            return
        }
        if isLiveViewMouseButtonHeld {
            isLiveViewMouseButtonHeld = false
            releaseTransientInputState()
        }
        let sanitized = config.sanitized()
        let liveSession = active.session
        Task {
            await liveSession.update(config: sanitized)
        }
    }

    private func mappedLiveViewTarget(_ point: PadNormalizedPoint, for active: ActiveLiveView) -> (CGPoint, String?, UInt32?)? {
        let snapshot = active.session.currentSnapshot
        guard snapshot.metadata.status == .streaming else { return nil }
        let frame = snapshot.globalFrame
        guard frame.width > 1, frame.height > 1 else { return nil }
        let clamped = point.clamped()
        let globalPoint = CGPoint(
            x: frame.minX + CGFloat(clamped.x) * frame.width,
            y: frame.minY + CGFloat(clamped.y) * frame.height
        )
        return (globalPoint, snapshot.metadata.resolvedBundleID, snapshot.metadata.resolvedWindowID)
    }

    private func handleLiveViewPointer(
        streamID: String,
        point: PadNormalizedPoint,
        action: PadLiveViewPointerAction,
        session: ClientSession
    ) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id,
              let (globalPoint, bundleID, windowID) = mappedLiveViewTarget(point, for: active) else {
            return
        }
        switch action {
        case .leftDown:
            isLiveViewMouseButtonHeld = true
        case .leftUp:
            isLiveViewMouseButtonHeld = false
        default:
            break
        }
        let executor = self.executor
        commandScheduler {
            executor.liveViewPointer(at: globalPoint, action: action, targetBundleID: bundleID, targetWindowID: windowID)
        }
    }

    private func handleLiveViewScroll(
        streamID: String,
        point: PadNormalizedPoint,
        dx: Double,
        dy: Double,
        phase: PadScrollPhase,
        session: ClientSession
    ) {
        guard dx.isFinite, dy.isFinite,
              let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id,
              let (globalPoint, bundleID, windowID) = mappedLiveViewTarget(point, for: active) else {
            return
        }
        let executor = self.executor
        commandScheduler {
            executor.liveViewScroll(at: globalPoint, dx: dx, dy: dy, phase: phase, targetBundleID: bundleID, targetWindowID: windowID)
        }
    }

    private func handleLiveViewActivateTarget(streamID: String, session: ClientSession) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id else {
            return
        }
        guard let bundleID = active.session.currentSnapshot.metadata.resolvedBundleID else { return }
        let executor = self.executor
        let liveSession = active.session
        commandScheduler {
            let ok = executor.activateApplication(bundleID: bundleID)
            if ok {
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    await liveSession.refreshTargetNow()
                }
            }
        }
    }

    // MARK: - Remote Screen Capture

    private func clearActiveCapture(for sessionID: UUID? = nil) {
        guard let current = activeCapture else { return }
        if let sessionID, current.sessionID != sessionID { return }
        current.expiryTask.cancel()
        activeCapture = nil
    }

    private func handleScreenCaptureRequest(
        requestID: String,
        displayID: UInt32?,
        requestPermissionPrompt: Bool,
        session: ClientSession
    ) {
        let sessionID = session.id
        let provider = screenCaptureProvider

        if !provider.hasScreenCapturePermission {
            if requestPermissionPrompt {
                _ = provider.requestScreenCapturePermission()
            }
            if !provider.hasScreenCapturePermission {
                if requestPermissionPrompt {
                    onScreenCapturePermissionRequested?()
                }
                send(
                    .screenCaptureError(
                        requestID: requestID,
                        reason: .permissionDenied,
                        message: "Mac 未授予屏幕录制权限"
                    ),
                    to: session
                )
                return
            }
        }

        Task { @MainActor [weak self] in
            do {
                let captured = try await provider.captureScreen(preferredDisplayID: displayID)
                let imageBox = CGImageBox(captured.fullImage)
                let preview = await Task.detached(priority: .userInitiated) {
                    PadScreenCaptureProcessor.encodePreviewJPEG(from: imageBox.image)
                }.value

                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }

                guard let preview else {
                    self.send(
                        .screenCaptureError(
                            requestID: requestID,
                            reason: .captureFailed,
                            message: "生成截屏预览失败，请重试"
                        ),
                        to: target
                    )
                    return
                }

                let captureID = UUID().uuidString
                self.clearActiveCapture()
                let expiryTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(180))
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled, self.activeCapture?.captureID == captureID else { return }
                    self.clearActiveCapture()
                }
                self.activeCapture = ActiveCapture(
                    captureID: captureID,
                    sessionID: sessionID,
                    fullImage: captured.fullImage,
                    expiryTask: expiryTask
                )

                self.send(
                    .screenCaptureFrame(
                        requestID: requestID,
                        captureID: captureID,
                        displayID: captured.displayID,
                        displays: captured.displays,
                        pixelWidth: captured.fullImage.width,
                        pixelHeight: captured.fullImage.height,
                        windows: Array(captured.windows.prefix(PadServiceConstants.maxCaptureWindows)),
                        previewJPEG: preview
                    ),
                    to: target
                )
            } catch let error as PadScreenCaptureProviderError {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .screenCaptureError(requestID: requestID, reason: error.reason, message: error.userMessage),
                    to: target
                )
            } catch {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .screenCaptureError(
                        requestID: requestID,
                        reason: .captureFailed,
                        message: "截屏失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
    }

    private func handleScreenCaptureCommit(
        requestID: String,
        captureID: String,
        cropRect: PadNormalizedRect,
        annotations: [PadCaptureAnnotation],
        action: PadCaptureAction,
        targetBundleID: String?,
        session: ClientSession
    ) {
        let sessionID = session.id
        guard let active = activeCapture, active.captureID == captureID, active.sessionID == sessionID else {
            send(
                .screenCaptureCommitResult(
                    requestID: requestID,
                    ok: false,
                    message: "截屏画面已过期，请重新截取"
                ),
                to: session
            )
            return
        }

        guard cropRect.isValid else {
            send(
                .screenCaptureCommitResult(
                    requestID: requestID,
                    ok: false,
                    message: "选区无效，请重新框选"
                ),
                to: session
            )
            return
        }

        let imageBox = CGImageBox(active.fullImage)
        let executor = self.executor
        let provider = self.screenCaptureProvider

        switch action {
        case .copyToClipboard, .pasteToFrontmostApp:
            commandScheduler { [weak self] in
                guard let rendered = PadScreenCaptureProcessor.cropAndRender(
                    image: imageBox.image,
                    cropRect: cropRect,
                    annotations: annotations
                ), let png = PadScreenCaptureProcessor.encodePNG(from: rendered) else {
                    Task { @MainActor [weak self] in
                        self?.sendCaptureCommitResult(
                            requestID: requestID,
                            sessionID: sessionID,
                            ok: false,
                            message: "裁剪截图失败，请重试"
                        )
                    }
                    return
                }
                let result: PadCommandExecutionResult = switch action {
                case .copyToClipboard:
                    executor.copyPNGToClipboard(png)
                case .pasteToFrontmostApp:
                    executor.pasteCapturedPNG(png, targetBundleID: targetBundleID)
                default:
                    PadCommandExecutionResult(ok: false, message: "不支持的操作")
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !result.ok { self.lastError = result.message }
                    self.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: result.ok,
                        message: result.message
                    )
                }
            }
        case .ocrCopy, .ocrPaste:
            Task { @MainActor [weak self] in
                let cropped = await Task.detached(priority: .userInitiated) {
                    PadScreenCaptureProcessor.cropAndRender(
                        image: imageBox.image,
                        cropRect: cropRect,
                        annotations: []
                    ).map(CGImageBox.init)
                }.value

                guard let cropped else {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "裁剪文字区域失败，请重试"
                    )
                    return
                }

                let recognizedText: String
                do {
                    recognizedText = try await provider.recognizeText(in: cropped.image)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                } catch {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "文字识别失败：\(error.localizedDescription)"
                    )
                    return
                }

                guard !recognizedText.isEmpty else {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "未识别到文字"
                    )
                    return
                }

                guard let self, self.authorizedSessionID == sessionID else { return }
                self.commandScheduler { [weak self] in
                    let result: PadCommandExecutionResult = switch action {
                    case .ocrCopy:
                        executor.copyTextToClipboard(recognizedText)
                    case .ocrPaste:
                        executor.pasteCapturedText(recognizedText)
                    default:
                        PadCommandExecutionResult(ok: false, message: "不支持的操作")
                    }
                    Task { @MainActor [weak self] in
                        self?.sendCaptureCommitResult(
                            requestID: requestID,
                            sessionID: sessionID,
                            ok: result.ok,
                            message: result.message,
                            extractedText: recognizedText
                        )
                    }
                }
            }
        case .exportToClient:
            Task { @MainActor [weak self] in
                let exported = await Task.detached(priority: .userInitiated) { () -> Data? in
                    guard let rendered = PadScreenCaptureProcessor.cropAndRender(
                        image: imageBox.image,
                        cropRect: cropRect,
                        annotations: annotations
                    ) else {
                        return nil
                    }
                    return PadScreenCaptureProcessor.encodeExportForClient(from: rendered)
                }.value

                guard let self else { return }
                guard let exported else {
                    self.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "导出图片失败或超出大小限制"
                    )
                    return
                }
                self.sendCaptureCommitResult(
                    requestID: requestID,
                    sessionID: sessionID,
                    ok: true,
                    message: nil,
                    exportedImage: exported
                )
            }
        }
    }

    private func sendCaptureCommitResult(
        requestID: String,
        sessionID: UUID,
        ok: Bool,
        message: String?,
        extractedText: String? = nil,
        exportedImage: Data? = nil
    ) {
        guard authorizedSessionID == sessionID,
              let target = sessions[sessionID],
              case .authorized = target.authState else {
            return
        }
        send(
            .screenCaptureCommitResult(
                requestID: requestID,
                ok: ok,
                message: message,
                extractedText: extractedText,
                exportedImage: exportedImage
            ),
            to: target
        )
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
