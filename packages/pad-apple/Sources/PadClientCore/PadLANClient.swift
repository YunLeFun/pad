import PadMotionTransport
import Foundation
import Network
import Observation
import PadProtocol

/// Represents a Mac host discovered on the local network or over AWDL.
public struct PadDiscoveredHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let endpoint: NWEndpoint

    public init(name: String, endpoint: NWEndpoint) {
        self.id = name
        self.name = name
        self.endpoint = endpoint
    }
}

public enum PadConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(hostName: String)
    case awaitingApproval(hostName: String, deviceCode: String)
    case connected(hostName: String)
    case failed(message: String)
}

enum PadClientTransportState: Sendable {
    case preparing
    case ready
    case failed(String)
    case failedIssue(PadNetworkIssue)
    case cancelled
}

enum PadDiscoveryState: Sendable {
    case ready
    case failed(String)
    case failedIssue(PadNetworkIssue)
    case cancelled
}

/// Callbacks are passed once into `start(...)` so network-queue handlers never share mutable
/// callback properties with main-actor teardown.
protocol PadClientTransport: AnyObject, Sendable {
    var remoteHost: NWEndpoint.Host? { get }
    func start(
        queue: DispatchQueue,
        onStateChange: @escaping @Sendable (PadClientTransportState) -> Void
    )
    func send(data: Data, completion: @escaping @Sendable (String?) -> Void)
    func receive(handler: @escaping @Sendable (Data?, Bool, String?) -> Void)
    func cancel()
}

extension PadClientTransport {
    var remoteHost: NWEndpoint.Host? { nil }
}

protocol PadDiscoveryBrowser: AnyObject, Sendable {
    func start(
        queue: DispatchQueue,
        onResultsChange: @escaping @Sendable ([PadDiscoveredHost]) -> Void,
        onStateChange: @escaping @Sendable (PadDiscoveryState) -> Void
    )
    func cancel()
}

private final class NWPadClientTransport: PadClientTransport, @unchecked Sendable {
    var remoteHost: NWEndpoint.Host? {
        guard case let .hostPort(host, _) = connection.currentPath?.remoteEndpoint else { return nil }
        return host
    }

    private let connection: NWConnection

    init(endpoint: NWEndpoint) {
        let parameters = NWParameters.tcp
        parameters.serviceClass = .responsiveData
        parameters.includePeerToPeer = !UserDefaults.standard.bool(forKey: "yunpad.localNetworkOnly")
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        parameters.defaultProtocolStack.transportProtocol = tcpOptions
        self.connection = NWConnection(to: endpoint, using: parameters)
    }

    func start(
        queue: DispatchQueue,
        onStateChange: @escaping @Sendable (PadClientTransportState) -> Void
    ) {
        connection.stateUpdateHandler = { state in
            switch state {
            case .preparing, .setup:
                onStateChange(.preparing)
            case .ready:
                onStateChange(.ready)
            case let .failed(error):
                onStateChange(.failedIssue(PadNetworkIssue.from(nwError: error, isDiscovery: false)))
            case .cancelled:
                onStateChange(.cancelled)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func send(data: Data, completion: @escaping @Sendable (String?) -> Void) {
        connection.send(content: data, completion: .contentProcessed { error in
            completion(error?.localizedDescription)
        })
    }

    func receive(handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            handler(data, isComplete, error?.localizedDescription)
        }
    }

    func cancel() {
        connection.cancel()
    }
}

private final class NWPadDiscoveryBrowser: PadDiscoveryBrowser, @unchecked Sendable {
    private let browser: NWBrowser

    init() {
        let descriptor = NWBrowser.Descriptor.bonjour(type: PadServiceConstants.bonjourTCPType, domain: nil)
        let parameters = NWParameters()
        parameters.includePeerToPeer = !UserDefaults.standard.bool(forKey: "yunpad.localNetworkOnly")
        self.browser = NWBrowser(for: descriptor, using: parameters)
    }

    func start(
        queue: DispatchQueue,
        onResultsChange: @escaping @Sendable ([PadDiscoveredHost]) -> Void,
        onStateChange: @escaping @Sendable (PadDiscoveryState) -> Void
    ) {
        browser.browseResultsChangedHandler = { results, _ in
            let hosts: [PadDiscoveredHost] = results.compactMap { result in
                if case let .service(name, _, _, _) = result.endpoint {
                    return PadDiscoveredHost(name: name, endpoint: result.endpoint)
                }
                return nil
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            onResultsChange(hosts)
        }
        browser.stateUpdateHandler = { state in
            switch state {
            case .ready:
                onStateChange(.ready)
            case let .failed(error):
                onStateChange(.failedIssue(PadNetworkIssue.from(nwError: error, isDiscovery: true)))
            case .cancelled:
                onStateChange(.cancelled)
            default:
                break
            }
        }
        browser.start(queue: queue)
    }

    func cancel() {
        browser.cancel()
    }
}

/// Pending app-level confirmation request pushed from the paired Mac.
public struct PadPendingApprovalRequest: Identifiable, Equatable, Sendable {
    public let id: String
    public let sessionID: UUID
    public let hostName: String
    public let title: String
    public let detail: String
    public let requireBiometric: Bool

    public init(
        id: String,
        sessionID: UUID,
        hostName: String,
        title: String,
        detail: String,
        requireBiometric: Bool
    ) {
        self.id = id
        self.sessionID = sessionID
        self.hostName = hostName
        self.title = title
        self.detail = detail
        self.requireBiometric = requireBiometric
    }
}

/// Bonjour / AWDL TCP client used by the YunPad iOS controller.
@MainActor
@Observable
public final class PadLANClient {
    public static let lastHostNameKey = "yunpad.lastHostName"
    public static let clientIDKey = "yunpad.clientID"

    public private(set) var discoveredHosts: [PadDiscoveredHost] = []
    public private(set) var connectionState: PadConnectionState = .disconnected
    public private(set) var discoveryError: String?
    public private(set) var discoveryIssue: PadNetworkIssue?
    public private(set) var connectionIssue: PadNetworkIssue?
    public private(set) var supportsExtendedKeys = false
    public private(set) var supportsFilePaste = false
    public private(set) var supportsImagePaste = false
    public private(set) var supportsMediaKeys = false
    public private(set) var supportsScreenCapture = false
    public private(set) var supportsPhoneMicrophone = false
    public var microphoneError: String?
    private var microphoneID: UUID?
    public var phoneMicrophoneActive: Bool { microphoneID != nil }
    public private(set) var phoneMicrophoneRecording = false
    @ObservationIgnored private var microphoneWire: MicrophoneWire?
    @ObservationIgnored private var microphoneChannel: MicrophoneWire.Channel?
    @ObservationIgnored private var pendingAudioPackets = 0
    @ObservationIgnored private var microphoneTimer: Task<Void, Never>?

    #if os(iOS)
    @ObservationIgnored private let capture = PhoneCapture()
    #endif

    /// Finish the current session before applying the preference for the next one.
    public func usesPhoneMicrophone(preferred: Bool) -> Bool {
        phoneMicrophoneActive || (preferred && !voiceInputActive)
    }

    public func togglePhoneMicrophone() {
        if phoneMicrophoneActive { stopPhoneMicrophone(); return }
        guard isConnected, pendingApprovalRequest == nil else { return }
        if voiceInputActive {
            _ = send(.keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false))
            return
        }
        #if os(iOS)
        guard supportsPhoneMicrophone else {
            microphoneError = "请更新 Mac 端云板后再使用 iPhone 麦克风。"
            return
        }
        microphoneError = nil
        let id = UUID()
        microphoneID = id
        microphoneTimer = Task { [weak self] in
            let allowed = await PhoneCapture.permission()
            guard self?.microphoneID == id else { return }
            guard allowed else {
                self?.microphoneError = "请在 iPhone 设置中允许云板使用麦克风。"
                self?.stopPhoneMicrophone(notify: false)
                return
            }
            let wire = MicrophoneWire()
            self?.microphoneWire = wire
            _ = self?.send(.microphoneStart(id: id, publicKey: wire.publicKey))
            try? await Task.sleep(for: .seconds(8))
            guard self?.microphoneID == id else { return }
            guard self?.phoneMicrophoneRecording == false else { return }
            self?.microphoneError = "麦克风连接超时，请重试。"
            self?.stopPhoneMicrophone()
        }
        #endif
    }

    public func stopPhoneMicrophone(notify: Bool = true) {
        guard let id = microphoneID else { return }
        microphoneID = nil
        phoneMicrophoneRecording = false
        pendingAudioPackets = 0
        microphoneTimer?.cancel()
        microphoneChannel = nil
        microphoneWire = nil
        #if os(iOS)
        capture.stop()
        #endif
        if notify && isConnected { _ = send(.microphoneStop(id: id, error: nil)) }
    }

    public private(set) var voiceInputActive = false
    public private(set) var supportsComposerFocus = false
    public private(set) var supportsBluetoothReminders = false
    @ObservationIgnored public var onReminderOffer: (@MainActor (UUID, UUID, Data) -> Void)?
    @ObservationIgnored public var onReminderStop: (@MainActor (UUID) -> Void)?
    public private(set) var supportsDialogPrompts = false
    public private(set) var dialogPrompt: PadDialogPrompt?
    @ObservationIgnored private var dialogObserver: UUID?
    @ObservationIgnored private var dialogRequest: UUID?
    @ObservationIgnored private var ignoredDialog: UUID?
    public private(set) var supportsSmartAction = false
    public private(set) var smartActionError: String?
    public private(set) var composerFocusFailed = false
    public private(set) var supportsBracketKeys = false
    public private(set) var supportsLiveView = false
    public private(set) var supportsAppSwitcher = false
    public private(set) var supportsFocusNavigation = false
    public private(set) var focusNavState: PadFocusNavState = .inactive
    public private(set) var focusBoundaryTick: UInt64 = 0
    public let codexBrowser = PadCodexBrowser()
    public private(set) var supportsCodexSelection = false
    public private(set) var supportsCodexArchive = false
    public private(set) var supportsCodexThreads = false
    public private(set) var runningApps: [PadRunningApp] = []
    public private(set) var isLoadingRunningApps = false
    public private(set) var liveViewState: PadLiveViewClientState = .idle
    public private(set) var liveViewTargets: [PadLiveViewTargetItem] = []
    public private(set) var liveViewTargetsError: String?
    public private(set) var liveViewStats = PadLiveViewStats()
    public private(set) var activeLiveViewStreamID: String?
    @ObservationIgnored public let liveViewSink = PadLiveViewVideoSink()
    public private(set) var hostAppIcon: Data?
    public private(set) var hostFrontmostApp: String?
    public private(set) var hostFrontmostBundleID: String?
    public private(set) var lastConnectedHostName: String?
    public private(set) var activeSessionID: UUID?
    public private(set) var pendingApprovalRequest: PadPendingApprovalRequest?
    public let clientID: String
    public var autoReconnectEnabled = true

    public var deviceShortCode: String {
        PadDeviceIdentity.shortCode(for: clientID)
    }

    private enum TerminationReason {
        case userInitiated
        case switchingHost
        case transportLost(errorMessage: String?, issue: PadNetworkIssue? = nil)
        case rejectedOrIncompatible(message: String)
    }

    private struct PendingPasteRequest {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (Bool, String?) -> Void
    }

    private struct PendingCaptureRequest {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (Result<PadCaptureFramePayload, PadCaptureClientError>) -> Void
    }

    private struct PendingCaptureCommit {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (PadCaptureCommitOutcome) -> Void
    }

    @ObservationIgnored private let clientName: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "fun.yunle.pad.client", qos: .userInteractive)
    public var motionTiming: MotionTimingReport? { motionSender?.timing.report() }
    public var usingMotionUDP: Bool { motionSender?.active == true }
    @ObservationIgnored private var motionSender: MotionSender?
    @ObservationIgnored private var outstandingMoves = 0
    @ObservationIgnored private var pendingMove: (dx: Double, dy: Double)?
    @ObservationIgnored private let transportFactory: @Sendable (PadDiscoveredHost) -> any PadClientTransport
    @ObservationIgnored private let browserFactory: @Sendable () -> any PadDiscoveryBrowser
    @ObservationIgnored private let autoReconnectInterval: TimeInterval
    @ObservationIgnored private let browserRetryInterval: TimeInterval
    @ObservationIgnored private let transientBrowserRetryInterval: TimeInterval
    @ObservationIgnored private let pasteAckTimeout: Duration
    @ObservationIgnored private let now: @Sendable () -> Date

    @ObservationIgnored private var browser: (any PadDiscoveryBrowser)?
    @ObservationIgnored private var isBrowsingDesired = false
    @ObservationIgnored private var browserRetryTask: Task<Void, Never>?
    @ObservationIgnored private var consecutiveTransientDiscoveryFailures = 0
    @ObservationIgnored private var connection: (any PadClientTransport)?
    @ObservationIgnored private var connectingHostName: String?
    @ObservationIgnored private var intendedHostName: String?
    @ObservationIgnored private var frameBuffer = PadFrameBuffer()
    @ObservationIgnored private var userDisconnected = false
    @ObservationIgnored private var suppressAutoReconnect = false
    @ObservationIgnored private var lastAutoReconnectAttempt: Date?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPasteRequests: [String: PendingPasteRequest] = [:]
    @ObservationIgnored private var pendingCaptureRequests: [String: PendingCaptureRequest] = [:]
    @ObservationIgnored private var pendingCaptureCommits: [String: PendingCaptureCommit] = [:]
    typealias LiveViewReceiverFactory = @Sendable (
        _ streamID: String,
        _ host: NWEndpoint.Host,
        _ port: NWEndpoint.Port,
        _ key: Data,
        _ sink: PadLiveViewVideoSink,
        _ sinkGeneration: UInt64,
        _ onFirstFrameReady: @escaping @Sendable () -> Void,
        _ onRequestKeyframe: @escaping @Sendable () -> Void,
        _ onStats: @escaping @Sendable (PadLiveViewStats) -> Void,
        _ onDisconnect: @escaping @Sendable (String?) -> Void
    ) -> any PadLiveViewReceiving

    @ObservationIgnored private var liveViewReceiver: (any PadLiveViewReceiving)?
    @ObservationIgnored private var pendingLiveViewStartRequestID: String?
    @ObservationIgnored private var pendingLiveViewTargetsRequestID: String?
    @ObservationIgnored private var pendingRunningAppsRequestID: String?
    @ObservationIgnored private var lastLiveViewMetadata: PadLiveViewMetadata?
    @ObservationIgnored private let liveViewReceiverFactory: LiveViewReceiverFactory

    public convenience init(clientName: String = "iPhone", defaults: UserDefaults = .standard) {
        self.init(
            clientName: clientName,
            defaults: defaults,
            transportFactory: { NWPadClientTransport(endpoint: $0.endpoint) },
            browserFactory: { NWPadDiscoveryBrowser() },
            autoReconnectInterval: 2.0,
            browserRetryInterval: 2.0,
            transientBrowserRetryInterval: 0.2,
            pasteAckTimeout: .seconds(5),
            now: { Date() }
        )
    }

    init(
        clientName: String,
        defaults: UserDefaults,
        transportFactory: @escaping @Sendable (PadDiscoveredHost) -> any PadClientTransport,
        browserFactory: @escaping @Sendable () -> any PadDiscoveryBrowser,
        autoReconnectInterval: TimeInterval = 2.0,
        browserRetryInterval: TimeInterval = 2.0,
        transientBrowserRetryInterval: TimeInterval = 0.2,
        pasteAckTimeout: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() },
        liveViewReceiverFactory: @escaping LiveViewReceiverFactory = { streamID, host, port, key, sink, sinkGeneration, onFirstFrameReady, onRequestKeyframe, onStats, onDisconnect in
            LiveViewReceiver(
                streamID: streamID,
                host: host,
                port: port,
                key: key,
                sink: sink,
                sinkGeneration: sinkGeneration,
                onFirstFrameReady: onFirstFrameReady,
                onRequestKeyframe: onRequestKeyframe,
                onStats: onStats,
                onDisconnect: onDisconnect
            )
        }
    ) {
        self.clientName = clientName
        self.defaults = defaults
        self.transportFactory = transportFactory
        self.browserFactory = browserFactory
        self.autoReconnectInterval = autoReconnectInterval
        self.browserRetryInterval = browserRetryInterval
        self.transientBrowserRetryInterval = transientBrowserRetryInterval
        self.pasteAckTimeout = pasteAckTimeout
        self.now = now
        self.liveViewReceiverFactory = liveViewReceiverFactory
        self.lastConnectedHostName = defaults.string(forKey: Self.lastHostNameKey)

        if let savedID = defaults.string(forKey: Self.clientIDKey),
           !savedID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.clientID = savedID
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: Self.clientIDKey)
            self.clientID = generated
        }
    }

    deinit {
        probeTimeout?.cancel()
        reconnectTask?.cancel()
        browserRetryTask?.cancel()
        for pending in pendingPasteRequests.values {
            pending.timeoutTask.cancel()
        }
        for pending in pendingCaptureRequests.values {
            pending.timeoutTask.cancel()
        }
        for pending in pendingCaptureCommits.values {
            pending.timeoutTask.cancel()
        }
        browser?.cancel()
        connection?.cancel()
    }

    public var isConnected: Bool {
        if case .connected = connectionState { return true }
        return false
    }

    public func startBrowsing() {
        isBrowsingDesired = true
        browserRetryTask?.cancel()
        browserRetryTask = nil
        guard browser == nil else { return }

        let newBrowser = browserFactory()
        let browserToken = ObjectIdentifier(newBrowser)
        self.browser = newBrowser

        newBrowser.start(
            queue: networkQueue,
            onResultsChange: { [weak self] hosts in
                Task { @MainActor [weak self] in
                    guard let self, let current = self.browser, ObjectIdentifier(current) == browserToken else {
                        return
                    }
                    self.discoveredHosts = hosts
                    self.attemptAutoReconnectIfNeeded()
                }
            },
            onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, let current = self.browser, ObjectIdentifier(current) == browserToken else {
                        return
                    }
                    switch state {
                    case .ready:
                        self.consecutiveTransientDiscoveryFailures = 0
                        self.discoveryError = nil
                        self.discoveryIssue = nil
                    case let .failed(message):
                        self.handleDiscoveryFailure(
                            issue: PadNetworkIssue.from(message: message, isDiscovery: true),
                            browser: current
                        )
                    case let .failedIssue(issue):
                        self.handleDiscoveryFailure(issue: issue, browser: current)
                    case .cancelled:
                        self.discoveredHosts = []
                        self.browser = nil
                        self.scheduleBrowserRetryIfNeeded()
                    }
                }
            }
        )
    }

    /// Recreate the browser and transport with the selected interface policy.
    public func reloadNetworkPreference() {
        stopBrowsing()
        terminateConnection(reason: .switchingHost, expectedSessionID: activeSessionID)
        startBrowsing()
    }

    public func stopBrowsing() {
        isBrowsingDesired = false
        consecutiveTransientDiscoveryFailures = 0
        browserRetryTask?.cancel()
        browserRetryTask = nil
        cancelScheduledReconnect()
        let activeBrowser = browser
        browser = nil
        activeBrowser?.cancel()
        discoveredHosts = []
    }

    /// Cancels any stale browser, clears discovery error state, and starts a fresh browse immediately.
    public func retryDiscovery() {
        stopBrowsing()
        discoveryError = nil
        discoveryIssue = nil
        consecutiveTransientDiscoveryFailures = 0
        startBrowsing()
        attemptAutoReconnectIfNeeded()
    }

    @ObservationIgnored private var sceneActive = true
    @ObservationIgnored private var probeID: UUID?
    @ObservationIgnored private var probeTimeout: Task<Void, Never>?
    @ObservationIgnored private var liveConfig: PadLiveViewConfig?
    @ObservationIgnored private var pendingLiveResume: (config: PadLiveViewConfig, prompt: Bool)?

    private func cancelProbe() {
        probeTimeout?.cancel()
        probeTimeout = nil
        probeID = nil
    }

    public func handleScenePhaseInactive() {
        sceneActive = false
        cancelProbe()
        if activeLiveViewStreamID != nil || liveViewState == .connecting {
            let config = liveConfig
            stopLiveView()
            if let config { pendingLiveResume = (config, false) }
        }
    }

    private func resumeLiveViewIfReady() {
        guard sceneActive, probeID == nil, isConnected, supportsLiveView,
              let resume = pendingLiveResume else { return }
        requestLiveViewTargets()
        startLiveView(config: resume.config, requestPermissionPrompt: resume.prompt)
    }

    public func handleScenePhaseActive() {
        sceneActive = true
        startBrowsing()
        attemptAutoReconnectIfNeeded()
        guard isConnected, let session = activeSessionID, probeID == nil else { return }
        let id = UUID()
        probeID = id
        _ = sendRaw(.ping(id: id), sessionID: session)
        probeTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, self.probeID == id else { return }
            self.terminateConnection(reason: .transportLost(errorMessage: "Mac 响应超时", issue: nil),
                                     expectedSessionID: session)
        }
    }

    public func clearRememberedHost() {
        lastConnectedHostName = nil
        intendedHostName = nil
        defaults.removeObject(forKey: Self.lastHostNameKey)
    }

    public func connect(to host: PadDiscoveredHost) {
        pendingLiveResume = nil
        beginConnection(to: host)
    }

    private func beginConnection(to host: PadDiscoveredHost) {
        userDisconnected = false
        suppressAutoReconnect = false
        intendedHostName = host.name
        terminateConnection(reason: .switchingHost, expectedSessionID: activeSessionID)

        let sessionID = UUID()
        let transport = transportFactory(host)
        self.activeSessionID = sessionID
        self.connection = transport
        self.connectingHostName = host.name
        self.frameBuffer = PadFrameBuffer()
        self.connectionIssue = nil
        self.connectionState = .connecting(hostName: host.name)

        transport.start(queue: networkQueue) { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                switch state {
                case .preparing:
                    break
                case .ready:
                    guard let activeTransport = self.connection else { return }
                    let hello = PadCommand.hello(
                        clientID: self.clientID,
                        clientName: self.clientName,
                        protocolVersion: PadServiceConstants.protocolVersion, motionV1: true
                    )
                    _ = self.sendRaw(hello, sessionID: sessionID)
                    self.receiveLoop(on: activeTransport, sessionID: sessionID)
                case let .failed(message):
                    self.terminateConnection(
                        reason: .transportLost(
                            errorMessage: message,
                            issue: PadNetworkIssue.from(message: message, isDiscovery: false)
                        ),
                        expectedSessionID: sessionID
                    )
                case let .failedIssue(issue):
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: issue.technicalDetail, issue: issue),
                        expectedSessionID: sessionID
                    )
                case .cancelled:
                    // Intentional closures clear activeSessionID before cancel(); reaching here means unexpected loss.
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: nil),
                        expectedSessionID: sessionID
                    )
                }
            }
        }
    }

    public func disconnect() {
        terminateConnection(reason: .userInitiated, expectedSessionID: activeSessionID)
    }

    public func ignoreDialog(_ id: UUID) {
        guard dialogPrompt?.id == id else { return }
        ignoredDialog = id
        dialogPrompt = nil
    }

    public func observeDialogs(session: UUID) async {
        guard session == activeSessionID else { return }
        let observer = UUID()
        dialogObserver = observer
        defer {
            if dialogObserver == observer {
                dialogObserver = nil
                dialogRequest = nil
                dialogPrompt = nil
            }
        }
        while !Task.isCancelled, session == activeSessionID, isConnected, supportsDialogPrompts,
              dialogObserver == observer, pendingApprovalRequest == nil {
            if dialogRequest != nil { dialogPrompt = nil }
            let request = UUID()
            dialogRequest = request
            _ = sendRaw(.dialogProbe(request: request), sessionID: session)
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { break }
        }
    }

    public func observeCodexSelection(session: UUID) async {
        guard session == activeSessionID else { return }
        defer { if session == activeSessionID { codexBrowser.clearSelection() } }
        while !Task.isCancelled, session == activeSessionID, isConnected, supportsCodexSelection,
              hostFrontmostBundleID == PadAppProfile.codexBundleID, pendingApprovalRequest == nil {
            if let token = codexBrowser.beginSelection() {
                _ = sendRaw(.codexSelectionRequest(request: token), sessionID: session)
            }
            do { try await Task.sleep(for: .milliseconds(1250)) } catch { break }
        }
    }

    private func sendProjectPage(_ command: PadCommand?, session: UUID) {
        guard let command else { return }
        if !sendRaw(command, sessionID: session) {
            codexBrowser.endProject("无法加载项目会话，请检查连接。")
        }
    }

    private func loadCurrentProject(session: UUID, refresh: Bool = false) {
        guard supportsCodexSelection, isConnected, activeSessionID == session,
              hostFrontmostBundleID == PadAppProfile.codexBundleID,
              pendingApprovalRequest == nil else { return }
        sendProjectPage(codexBrowser.beginProject(refresh: refresh), session: session)
    }

    public func requestCodexThreads(session: UUID, more: Bool = false) {
        guard session == activeSessionID, supportsCodexThreads, isConnected,
              pendingApprovalRequest == nil, let id = codexBrowser.begin(more: more) else { return }
        if !more { loadCurrentProject(session: session, refresh: true) }
        if !sendRaw(.codexList(request: id, more: more), sessionID: session) {
            codexBrowser.finish("无法加载会话，请检查连接。")
        }
    }

    public func openCodexThread(_ thread: PadCodexThread, session: UUID) {
        guard session == activeSessionID, supportsCodexThreads, isConnected,
              pendingApprovalRequest == nil, let id = codexBrowser.begin(target: thread) else { return }
        if !sendRaw(.codexOpen(request: id, thread: thread.id), sessionID: session) {
            codexBrowser.finish("无法打开会话，请检查连接。")
        }
    }

    /// Reject stale selections if the session or foreground application changed.
    public func sendCodexNavigation(_ shortcut: PadShortcut, sessionID: UUID) -> Bool {
        guard activeSessionID == sessionID, pendingApprovalRequest == nil,
              PadAppProfile.resolve(frontmostAppName: hostFrontmostApp,
                                    bundleIdentifier: hostFrontmostBundleID).kind == .codex,
              let command = shortcut.command(extendedKeys: supportsExtendedKeys) else { return false }
        return send(command)
    }

    public func supportsKeyCode(in command: PadCommand) -> Bool {
        switch command {
        case .codexArchive: return supportsCodexArchive
        case .reminderPair, .reminderStop: return supportsBluetoothReminders
        case .dialogProbe, .dialogReply: return supportsDialogPrompts
        case .smartAction: return supportsSmartAction
        case .focusCodexComposer: return supportsComposerFocus
        case let .keyTap(key, _, _), let .keyState(key, _, _), let .modifierTap(key):
            return supportsBracketKeys || (key != .leftBracket && key != .rightBracket)
        default: return true
        }
    }

    @discardableResult
    public func send(_ command: PadCommand) -> Bool {
        guard supportsKeyCode(in: command) else { return false }
        guard isConnected, let sessionID = activeSessionID else {
            return false
        }
        if case let .codexArchive(request, thread) = command {
            guard pendingApprovalRequest == nil, codexBrowser.beginArchive(request, thread: thread) else { return false }
            guard sendRaw(command, sessionID: sessionID) else {
                codexBrowser.archived(request, error: "无法发送归档请求，请检查连接。")
                return false
            }
            return true
        }
        if case let .dialogReply(id, action) = command {
            guard let prompt = dialogPrompt, prompt.id == id, prompt.bundleID == hostFrontmostBundleID,
                  prompt.label(for: action) != nil, pendingApprovalRequest == nil else { return false }
            smartActionError = nil
            guard sendRaw(command, sessionID: sessionID) else { return false }
            ignoreDialog(id)
            return true
        }
        if case .smartAction(_, let target) = command {
            guard target == hostFrontmostBundleID, pendingApprovalRequest == nil else { return false }
            smartActionError = nil
        }
        if command == .focusCodexComposer { composerFocusFailed = false }
        if motionSender?.send(command) == true { return true }
        if case let .pointerDelta(dx, dy) = command {
            guard dx.isFinite, dy.isFinite else { return false }
            // Send the leading sample immediately. Only accumulate while the local
            // transport is busy, without a timer or a round trip to the host.
            if outstandingMoves > 0 {
                if let pending = pendingMove {
                    let x = pending.dx + dx
                    let y = pending.dy + dy
                    if pending.dx * dx >= 0, pending.dy * dy >= 0, x.isFinite, y.isFinite {
                        pendingMove = (x, y)
                        return true
                    }
                    flushPendingMove(sessionID: sessionID)
                }
                pendingMove = (dx, dy)
                return true
            }
        }
        return sendRaw(command, sessionID: sessionID)
    }

    private func flushPendingMove(sessionID: UUID) {
        guard let move = pendingMove else { return }
        pendingMove = nil
        _ = sendRaw(.pointerDelta(dx: move.dx, dy: move.dy), sessionID: sessionID)
    }

    /// Sends text with an application-level request ID and invokes `completion` only after
    /// the host returns `.pasteResult`, the transport fails, or the acknowledgement times out.
    public func sendPasteText(
        requestID: String,
        sessionID: UUID,
        text: String,
        pressReturnAfter: Bool,
        completion: @escaping @MainActor (Bool, String?) -> Void
    ) {
        sendPaste(.pasteText(requestID: requestID, text: text, pressReturnAfter: pressReturnAfter),
                  requestID: requestID, sessionID: sessionID, completion: completion)
    }

    public func sendPasteFile(name: String, data: Data, sessionID: UUID, targetBundleID: String,
                              progress: @escaping @MainActor (Double) -> Void,
                              completion: @escaping @MainActor (Bool, String?) -> Void) {
        let transfer = UUID()
        func sendChunk(at offset: Int) {
            guard supportsFilePaste, pendingApprovalRequest == nil,
                  hostFrontmostBundleID == targetBundleID, !targetBundleID.isEmpty,
                  PadFileChunk.validName(name), (1...PadFileChunk.maxBytes).contains(data.count) else {
                completion(false, "请检查文件、Mac 连接和当前应用")
                return
            }
            let end = min(data.count, offset + PadFileChunk.chunkBytes)
            let chunk = PadFileChunk(transferID: transfer, name: name, target: targetBundleID,
                                     total: data.count, offset: offset, data: data.subdata(in: offset..<end))
            let id = UUID().uuidString
            sendPaste(.pasteFile(requestID: id, chunk: chunk), requestID: id, sessionID: sessionID) { ok, message in
                guard ok else { completion(false, message); return }
                progress(Double(end) / Double(data.count))
                if end == data.count { completion(true, message) }
                else { sendChunk(at: end) }
            }
        }
        sendChunk(at: 0)
    }

    public func sendPasteImage(data: Data, sessionID: UUID, targetBundleID: String,
                               completion: @escaping @MainActor (Bool, String?) -> Void) {
        guard supportsImagePaste, pendingApprovalRequest == nil,
              hostFrontmostBundleID == targetBundleID, !targetBundleID.isEmpty,
              !data.isEmpty, data.count <= PadServiceConstants.maxImageBytes else {
            completion(false, "请检查图片、Mac 连接和当前应用")
            return
        }
        let id = UUID().uuidString
        sendPaste(.pasteImage(requestID: id, data: data, targetBundleID: targetBundleID),
                  requestID: id, sessionID: sessionID, completion: completion)
    }

    /// Requests a single frozen screen frame and normalized window list from the paired Mac host.
    public func requestScreenCapture(
        displayID: UInt32? = nil,
        requestPermissionPrompt: Bool = false,
        sessionID: UUID,
        completion: @escaping @MainActor (Result<PadCaptureFramePayload, PadCaptureClientError>) -> Void
    ) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(.failure(.disconnected))
            return
        }
        guard supportsScreenCapture else {
            completion(.failure(.unsupportedHost))
            return
        }
        let requestID = UUID().uuidString
        let command = PadCommand.screenCaptureRequest(
            requestID: requestID,
            displayID: displayID,
            requestPermissionPrompt: requestPermissionPrompt
        )
        let frame: Data
        do {
            frame = try PadFrameCodec.encode(command)
        } catch {
            completion(.failure(.failed(.captureFailed, "截屏请求编码失败")))
            return
        }
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(8))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingCaptureRequest(
                requestID: requestID,
                sessionID: sessionID,
                result: .failure(.timedOut)
            )
        }
        pendingCaptureRequests[requestID] = PendingCaptureRequest(
            sessionID: sessionID,
            timeoutTask: timeoutTask,
            completion: completion
        )
        flushPendingMove(sessionID: sessionID)
        transport.send(data: motionSender?.ordered(frame) ?? frame) { [weak self] errorMessage in
            guard let errorMessage else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.terminateConnection(
                    reason: .transportLost(errorMessage: errorMessage),
                    expectedSessionID: sessionID
                )
            }
        }
    }

    /// Commits crop coordinates and vector annotations to the Mac host for lossless output or OCR.
    public func commitScreenCapture(
        captureID: String,
        cropRect: PadNormalizedRect,
        annotations: [PadCaptureAnnotation],
        action: PadCaptureAction,
        targetBundleID: String?,
        sessionID: UUID,
        completion: @escaping @MainActor (PadCaptureCommitOutcome) -> Void
    ) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(PadCaptureCommitOutcome(ok: false, message: "未连接 Mac"))
            return
        }
        guard supportsScreenCapture else {
            completion(PadCaptureCommitOutcome(ok: false, message: "Mac 端云板版本较旧"))
            return
        }
        let requestID = UUID().uuidString
        let command = PadCommand.screenCaptureCommit(
            requestID: requestID,
            captureID: captureID,
            cropRect: cropRect,
            annotations: annotations,
            action: action,
            targetBundleID: targetBundleID
        )
        let frame: Data
        do {
            frame = try PadFrameCodec.encode(command)
        } catch {
            completion(PadCaptureCommitOutcome(ok: false, message: "标注数据过大，请减少笔画后重试"))
            return
        }
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingCaptureCommit(
                requestID: requestID,
                sessionID: sessionID,
                outcome: PadCaptureCommitOutcome(ok: false, message: "等待 Mac 处理超时")
            )
        }
        pendingCaptureCommits[requestID] = PendingCaptureCommit(
            sessionID: sessionID,
            timeoutTask: timeoutTask,
            completion: completion
        )
        flushPendingMove(sessionID: sessionID)
        transport.send(data: motionSender?.ordered(frame) ?? frame) { [weak self] errorMessage in
            guard let errorMessage else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.terminateConnection(
                    reason: .transportLost(errorMessage: errorMessage),
                    expectedSessionID: sessionID
                )
            }
        }
    }

    /// Tells the Mac host to drop the ephemeral frozen frame from memory immediately.
    public func cancelScreenCapture(captureID: String, sessionID: UUID) {
        guard isConnected, activeSessionID == sessionID else { return }
        _ = sendRaw(.screenCaptureCancel(captureID: captureID), sessionID: sessionID)
    }

    // MARK: - On-Demand Live View

    public func requestLiveViewTargets() {
        guard isConnected, let sessionID = activeSessionID, supportsLiveView else { return }
        let requestID = UUID().uuidString
        pendingLiveViewTargetsRequestID = requestID
        liveViewTargetsError = nil
        _ = sendRaw(.liveViewTargetsRequest(requestID: requestID), sessionID: sessionID)
    }

    public func startLiveView(config: PadLiveViewConfig, requestPermissionPrompt: Bool = false) {
        guard isConnected, let sessionID = activeSessionID else {
            liveViewState = .error("未连接 Mac")
            return
        }
        guard supportsLiveView else {
            liveViewState = .error("请先更新 Mac 端云板以支持随身看屏")
            return
        }
        guard sceneActive, probeID == nil else {
            pendingLiveResume = (config, requestPermissionPrompt)
            return
        }
        pendingLiveResume = nil
        liveConfig = config
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        activeLiveViewStreamID = nil
        lastLiveViewMetadata = nil
        liveViewStats = PadLiveViewStats()
        liveViewSink.reset(removingDisplayedImage: true)
        let requestID = UUID().uuidString
        pendingLiveViewStartRequestID = requestID
        liveViewState = .connecting
        _ = sendRaw(
            .liveViewStart(
                requestID: requestID,
                config: config.sanitized(),
                requestPermissionPrompt: requestPermissionPrompt
            ),
            sessionID: sessionID
        )
    }

    public func updateLiveView(config: PadLiveViewConfig) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        liveConfig = config
        _ = sendRaw(.liveViewUpdate(streamID: streamID, config: config.sanitized()), sessionID: sessionID)
    }

    public func stopLiveView() {
        pendingLiveResume = nil
        liveConfig = nil
        let streamID = activeLiveViewStreamID
        let hadPendingStart = pendingLiveViewStartRequestID != nil
        let sessionID = activeSessionID
        teardownLiveViewLocal(resetTargets: false)
        if let sessionID, isConnected, (streamID != nil || hadPendingStart) {
            _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
        }
    }

    public func requestLiveViewKeyframe() {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewRequestKeyframe(streamID: streamID), sessionID: sessionID)
    }

    public func sendLiveViewPointer(point: PadNormalizedPoint, action: PadLiveViewPointerAction) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewPointer(streamID: streamID, point: point.clamped(), action: action), sessionID: sessionID)
    }

    public func sendLiveViewScroll(point: PadNormalizedPoint, dx: Double, dy: Double, phase: PadScrollPhase) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID,
              dx.isFinite, dy.isFinite else { return }
        _ = sendRaw(.liveViewScroll(streamID: streamID, point: point.clamped(), dx: dx, dy: dy, phase: phase), sessionID: sessionID)
    }

    public func activateLiveViewTarget() {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewActivateTarget(streamID: streamID), sessionID: sessionID)
    }

    // MARK: - App Switcher

    @discardableResult
    public func requestRunningApps() -> Bool {
        guard isConnected, let sessionID = activeSessionID, supportsAppSwitcher else { return false }
        let requestID = UUID().uuidString
        pendingRunningAppsRequestID = requestID
        isLoadingRunningApps = true
        guard sendRaw(.runningAppsRequest(requestID: requestID), sessionID: sessionID) else {
            pendingRunningAppsRequestID = nil
            isLoadingRunningApps = false
            return false
        }
        return true
    }

    @discardableResult
    public func activateApp(bundleIdentifier: String) -> Bool {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isConnected, let sessionID = activeSessionID, supportsAppSwitcher else {
            return false
        }
        return sendRaw(.activateApp(bundleIdentifier: trimmed), sessionID: sessionID)
    }

    private func teardownLiveViewLocal(resetTargets: Bool) {
        pendingLiveViewStartRequestID = nil
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        activeLiveViewStreamID = nil
        lastLiveViewMetadata = nil
        liveViewStats = PadLiveViewStats()
        liveViewSink.reset(removingDisplayedImage: true)
        liveViewState = .idle
        if resetTargets {
            pendingLiveViewTargetsRequestID = nil
            liveViewTargets = []
            liveViewTargetsError = nil
        }
    }

    private func sendPaste(_ command: PadCommand, requestID: String, sessionID: UUID,
                           completion: @escaping @MainActor (Bool, String?) -> Void) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(false, "未连接 Mac，草稿已保留")
            return
        }
        let frame: Data
        do {
            frame = try PadFrameCodec.encode(command)
        } catch {
            completion(false, "内容过大或编码失败，草稿已保留")
            return
        }

        flushPendingMove(sessionID: sessionID)
        let timeout = pasteAckTimeout
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingPaste(
                requestID: requestID,
                sessionID: sessionID,
                ok: false,
                message: "等待 Mac 确认超时，草稿已保留"
            )
        }

        pendingPasteRequests[requestID] = PendingPasteRequest(
            sessionID: sessionID,
            timeoutTask: timeoutTask,
            completion: completion
        )

        transport.send(data: motionSender?.ordered(frame) ?? frame) { [weak self] errorMessage in
            guard let errorMessage else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.terminateConnection(
                    reason: .transportLost(errorMessage: errorMessage),
                    expectedSessionID: sessionID
                )
            }
        }
    }

    private func sendRaw(_ command: PadCommand, sessionID: UUID) -> Bool {
        guard activeSessionID == sessionID,
              let transport = connection,
              let frame = try? PadFrameCodec.encode(command) else {
            return false
        }
        let isMove: Bool
        if case .pointerDelta = command {
            isMove = true
            outstandingMoves += 1
        } else {
            isMove = false
            // A click, key, scroll phase or approval must never overtake motion.
            flushPendingMove(sessionID: sessionID)
        }
        let payload: Data
        switch command {
        case .motionSync, .motionStart: payload = frame
        default: payload = motionSender?.ordered(frame) ?? frame
        }
        let audioID: UUID?
        if case let .microphoneAudio(id, _) = command {
            audioID = id
            pendingAudioPackets += 1
        } else {
            audioID = nil
        }
        transport.send(data: payload) { [weak self] errorMessage in
            guard isMove || audioID != nil || errorMessage != nil else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                if let errorMessage {
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: errorMessage),
                        expectedSessionID: sessionID
                    )
                } else {
                    if let audioID {
                        if audioID == self.microphoneID { self.pendingAudioPackets -= 1 }
                        return
                    }
                    self.outstandingMoves -= 1
                    if self.outstandingMoves == 0 {
                        self.flushPendingMove(sessionID: sessionID)
                    }
                }
            }
        }
        return true
    }

    private func terminateConnection(reason: TerminationReason, expectedSessionID: UUID?) {
        if let expectedSessionID, activeSessionID != expectedSessionID {
            return
        }

        cancelProbe()
        // Never carry a permission prompt across sessions.
        pendingLiveResume?.prompt = false
        liveConfig = nil
        let previousConnection = connection
        let previousSessionID = activeSessionID
        connection = nil
        motionSender?.stop()
        motionSender = nil
        outstandingMoves = 0
        pendingMove = nil
        activeSessionID = nil
        connectingHostName = nil
        supportsExtendedKeys = false
        supportsFilePaste = false
        supportsImagePaste = false
        supportsMediaKeys = false
        supportsScreenCapture = false
        supportsPhoneMicrophone = false
        stopPhoneMicrophone()
        voiceInputActive = false
        supportsComposerFocus = false
        supportsBluetoothReminders = false
        supportsDialogPrompts = false
        dialogObserver = nil
        dialogRequest = nil
        dialogPrompt = nil
        ignoredDialog = nil
        supportsSmartAction = false
        smartActionError = nil
        composerFocusFailed = false
        supportsBracketKeys = false
        supportsLiveView = false
        supportsAppSwitcher = false
        supportsFocusNavigation = false
        focusNavState = .inactive
        focusBoundaryTick = 0
        supportsCodexArchive = false
        supportsCodexThreads = false
        supportsCodexSelection = false
        codexBrowser.reset()
        runningApps = []
        isLoadingRunningApps = false
        pendingRunningAppsRequestID = nil
        teardownLiveViewLocal(resetTargets: true)
        hostAppIcon = nil
        hostFrontmostApp = nil
        hostFrontmostBundleID = nil
        pendingApprovalRequest = nil

        switch reason {
        case .userInitiated:
            pendingLiveResume = nil
            cancelScheduledReconnect()
            userDisconnected = true
            suppressAutoReconnect = false
            intendedHostName = nil
            connectionIssue = nil
            connectionState = .disconnected
        case .switchingHost:
            cancelScheduledReconnect()
            connectionIssue = nil
            connectionState = .disconnected
        case let .transportLost(errorMessage, providedIssue):
            let resolvedIssue = providedIssue ?? errorMessage.map {
                PadNetworkIssue.from(message: $0, isDiscovery: false)
            }
            if resolvedIssue?.kind == .transientReset,
               autoReconnectEnabled, !userDisconnected, !suppressAutoReconnect {
                connectionIssue = nil
                connectionState = .disconnected
            } else if let errorMessage {
                connectionIssue = resolvedIssue
                connectionState = .failed(message: errorMessage)
            } else {
                connectionIssue = nil
                connectionState = .disconnected
            }
        case let .rejectedOrIncompatible(message):
            pendingLiveResume = nil
            cancelScheduledReconnect()
            suppressAutoReconnect = true
            connectionIssue = PadNetworkIssue.hostRejected(message: message)
            connectionState = .failed(message: message)
        }

        previousConnection?.cancel()

        if let previousSessionID {
            failPendingPastes(for: previousSessionID, message: "连接已断开，草稿已保留")
            failPendingCaptures(for: previousSessionID)
        }

        if case .transportLost = reason {
            attemptAutoReconnectIfNeeded()
        }
    }

    private func receiveLoop(on transport: any PadClientTransport, sessionID: UUID) {
        // Only capture `weak self` and `sessionID` (never strong `transport`) so callbacks cannot create retain cycles.
        transport.receive { [weak self] data, isComplete, errorMessage in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                if let data, !data.isEmpty {
                    do {
                        let commands = try self.frameBuffer.append(data)
                        for command in commands {
                            self.handleIncoming(command, sessionID: sessionID)
                            guard self.activeSessionID == sessionID else { return }
                        }
                    } catch {
                        self.terminateConnection(
                            reason: .transportLost(errorMessage: "协议解析失败"),
                            expectedSessionID: sessionID
                        )
                        return
                    }
                }
                if let errorMessage {
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: errorMessage),
                        expectedSessionID: sessionID
                    )
                    return
                }
                if isComplete {
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: nil),
                        expectedSessionID: sessionID
                    )
                    return
                }
                guard let activeTransport = self.connection else { return }
                self.receiveLoop(on: activeTransport, sessionID: sessionID)
            }
        }
    }

    public func respondToApproval(
        requestID: String,
        approved: Bool,
        authenticatedWithBiometrics: Bool,
        message: String? = nil
    ) {
        guard let pending = pendingApprovalRequest,
              pending.id == requestID else {
            return
        }
        pendingApprovalRequest = nil
        guard activeSessionID == pending.sessionID, isConnected else {
            return
        }
        _ = sendRaw(
            .approvalResponse(
                requestID: requestID,
                approved: approved,
                authenticatedWithBiometrics: authenticatedWithBiometrics,
                message: message
            ),
            sessionID: pending.sessionID
        )
    }

    private func handleIncoming(_ command: PadCommand, sessionID: UUID) {
        switch command {
        case let .microphoneStop(id, error):
            guard id == microphoneID else { return }
            stopPhoneMicrophone(notify: false)
            microphoneError = error
        case let .microphoneReady(id, peer):
            #if os(iOS)
            guard microphoneID == id, microphoneChannel == nil, let microphoneWire else { return }
            do {
                microphoneChannel = try microphoneWire.channel(peer: peer, id: id)
                try capture.start { [weak self] pcm in
                    Task { @MainActor in
                        guard let self, self.microphoneID == id else { return }
                        guard self.pendingAudioPackets < 6, let pcm, let packet = try? self.microphoneChannel?.seal(pcm),
                              self.send(.microphoneAudio(id: id, packet: packet)) else {
                            self.microphoneError = "无法传输麦克风音频。"
                            self.stopPhoneMicrophone()
                            return
                        }
                    }
                }
                phoneMicrophoneRecording = true
                microphoneTimer?.cancel()
                microphoneTimer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(300))
                    guard !Task.isCancelled, self?.microphoneID == id else { return }
                    self?.microphoneError = "本次收音已达 5 分钟，请重新开始。"
                    self?.stopPhoneMicrophone()
                }
            } catch {
                microphoneError = "无法启动 iPhone 麦克风，请检查音频设备。"
                stopPhoneMicrophone()
            }
            #endif
        case let .motionOffer(port, key):
            guard isConnected, motionSender == nil, key.count == 32, port > 0,
                  let host = (connection as? NWPadClientTransport)?.remoteHost,
                  let endpointPort = NWEndpoint.Port(rawValue: port) else { return }
            motionSender = MotionSender(host: host, port: endpointPort, key: key, queue: networkQueue) { [weak self] control in
                guard let self, self.activeSessionID == sessionID else { return }
                self.flushPendingMove(sessionID: sessionID)
                _ = self.sendRaw(control, sessionID: sessionID)
            }
        case let .pong(id):
            guard probeID == id else { return }
            cancelProbe()
            resumeLiveViewIfReady()
        case let .helloAck(accepted, status, hostName, _, reason):
            let displayHost = connectingHostName ?? hostName
            switch status {
            case .authorized where accepted:
                rememberHost(displayHost)
                lastAutoReconnectAttempt = nil
                connectionIssue = nil
                connectionState = .connected(hostName: displayHost)
            case .pendingApproval:
                connectionState = .awaitingApproval(hostName: displayHost, deviceCode: deviceShortCode)
            case .rejected, .protocolMismatch, .authorized:
                terminateConnection(
                    reason: .rejectedOrIncompatible(message: reason ?? "连接被 Mac 拒绝"),
                    expectedSessionID: sessionID
                )
            }
        case let .hostState(_, appName, bundleIdentifier, icon, extendedKeys, mediaKeys, imagePaste, screenCapture, liveView, bracketKeys, composerFocus, voiceInputActive, appSwitcher, codexThreads, phoneMicrophone, codexSelection, focusNavigation, filePaste, codexArchive, smartAction, dialogPrompts, bluetoothReminders):
            supportsPhoneMicrophone = phoneMicrophone == true
            supportsFilePaste = filePaste == true
            supportsImagePaste = imagePaste == true
            supportsExtendedKeys = extendedKeys == true
            supportsMediaKeys = mediaKeys == true
            supportsScreenCapture = screenCapture == true
            self.voiceInputActive = voiceInputActive == true
            supportsComposerFocus = composerFocus == true
            supportsBracketKeys = bracketKeys == true
            supportsLiveView = liveView == true
            supportsAppSwitcher = appSwitcher == true
            supportsFocusNavigation = focusNavigation == true
            if !supportsFocusNavigation {
                focusNavState = .inactive
            }
            supportsBluetoothReminders = bluetoothReminders == true
            supportsDialogPrompts = dialogPrompts == true
            if !supportsDialogPrompts || hostFrontmostBundleID != bundleIdentifier {
                dialogPrompt = nil
                dialogRequest = nil
            }
            supportsSmartAction = smartAction == true
            supportsCodexArchive = codexArchive == true
            supportsCodexThreads = codexThreads == true
            supportsCodexSelection = codexSelection == true
            if bundleIdentifier != PadAppProfile.codexBundleID || !supportsCodexSelection {
                codexBrowser.clearSelection()
            }
            hostAppIcon = icon.flatMap { $0.count <= 16_384 ? $0 : nil }
            hostFrontmostApp = appName
            hostFrontmostBundleID = bundleIdentifier
            resumeLiveViewIfReady()
        case let .codexSelection(request, thread):
            codexBrowser.selected(request, thread: thread)
            if thread != nil { loadCurrentProject(session: sessionID) }
        case let .codexPage(id, threads, more, message):
            if codexBrowser.isProjectRequest(id) {
                let next = codexBrowser.receiveProject(id, page: threads, more: more, error: message)
                sendProjectPage(next, session: sessionID)
            } else {
                codexBrowser.receive(id, threads: threads, more: more, error: message)
            }
        case let .codexArchived(id, message):
            codexBrowser.archived(id, error: message)
        case let .codexOpened(id, message):
            codexBrowser.opened(id, error: message)
            if message == nil { loadCurrentProject(session: sessionID) }
        case let .runningAppsResponse(requestID, apps):
            guard let expected = pendingRunningAppsRequestID, expected == requestID else {
                return
            }
            pendingRunningAppsRequestID = nil
            isLoadingRunningApps = false
            runningApps = apps.map { app in
                PadRunningApp(
                    bundleIdentifier: app.bundleIdentifier,
                    name: app.name,
                    isFrontmost: app.isFrontmost,
                    isHidden: app.isHidden,
                    iconPNG: app.iconPNG.flatMap { $0.count <= 16_384 ? $0 : nil }
                )
            }
        case let .liveViewTargetsResponse(requestID, targets):
            guard let expected = pendingLiveViewTargetsRequestID, expected == requestID else {
                return
            }
            pendingLiveViewTargetsRequestID = nil
            liveViewTargetsError = nil
            liveViewTargets = targets
        case let .liveViewOffer(requestID, streamID, port, key, metadata):
            guard isConnected, let expected = pendingLiveViewStartRequestID, expected == requestID else {
                _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
                return
            }
            pendingLiveViewStartRequestID = nil
            liveViewReceiver?.stop()
            liveViewReceiver = nil
            liveViewStats = PadLiveViewStats()

            guard key.count == 32,
                  port > 0,
                  let endpointPort = NWEndpoint.Port(rawValue: port),
                  let host = connection?.remoteHost else {
                activeLiveViewStreamID = nil
                lastLiveViewMetadata = nil
                liveViewSink.reset(removingDisplayedImage: true)
                liveViewState = .error("Mac 返回的画面通道参数无效")
                _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
                return
            }

            activeLiveViewStreamID = streamID
            lastLiveViewMetadata = metadata
            let sinkGeneration = liveViewSink.beginStream()
            liveViewState = metadata.status == .pausedMinimized || metadata.status == .targetUnavailable
                ? .paused(metadata)
                : .connecting

            let receiver = liveViewReceiverFactory(
                streamID,
                host,
                endpointPort,
                key,
                liveViewSink,
                sinkGeneration,
                { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.activeSessionID == sessionID,
                              self.activeLiveViewStreamID == streamID,
                              let meta = self.lastLiveViewMetadata,
                              meta.status == .streaming else {
                            return
                        }
                        self.liveViewState = .streaming(meta)
                    }
                },
                { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                        self.requestLiveViewKeyframe()
                    }
                },
                { [weak self] stats in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                        self.liveViewStats = stats
                    }
                },
                { [weak self] message in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                        self.liveViewReceiver = nil
                        self.activeLiveViewStreamID = nil
                        self.lastLiveViewMetadata = nil
                        self.liveViewStats = PadLiveViewStats()
                        self.liveViewSink.reset(removingDisplayedImage: true)
                        self.liveViewState = .error(message ?? "画面连接已断开")
                        _ = self.sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
                    }
                }
            )
            liveViewReceiver = receiver
            receiver.start()
        case let .liveViewState(metadata):
            guard activeLiveViewStreamID == metadata.streamID else { return }
            lastLiveViewMetadata = metadata
            switch metadata.status {
            case .starting:
                liveViewState = .connecting
            case .streaming:
                liveViewState = .streaming(metadata)
            case .pausedMinimized, .targetUnavailable:
                // Flush displayed image without invalidating receiver generation so resume keeps working.
                liveViewSink.flush(removingDisplayedImage: true)
                liveViewState = .paused(metadata)
            case .stopped:
                teardownLiveViewLocal(resetTargets: false)
                liveViewState = .idle
            }
        case let .liveViewError(requestID, streamID, reason, message):
            if let requestID, requestID == pendingLiveViewTargetsRequestID {
                pendingLiveViewTargetsRequestID = nil
                liveViewTargetsError = message
                if activeLiveViewStreamID == nil && pendingLiveViewStartRequestID == nil && reason == .permissionDenied {
                    liveViewState = .permissionDenied(message)
                }
                return
            }
            if let requestID {
                guard let expected = pendingLiveViewStartRequestID, requestID == expected else {
                    return
                }
                pendingLiveViewStartRequestID = nil
            } else {
                guard streamID == nil || streamID == activeLiveViewStreamID else {
                    return
                }
            }
            liveViewReceiver?.stop()
            liveViewReceiver = nil
            activeLiveViewStreamID = nil
            lastLiveViewMetadata = nil
            liveViewStats = PadLiveViewStats()
            liveViewSink.reset(removingDisplayedImage: true)
            liveViewState = reason == .permissionDenied ? .permissionDenied(message) : .error(message)
        case let .screenCaptureFrame(requestID, captureID, displayID, displays, pixelWidth, pixelHeight, windows, previewJPEG):
            let payload = PadCaptureFramePayload(
                captureID: captureID,
                displayID: displayID,
                displays: displays,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                windows: windows,
                previewJPEG: previewJPEG
            )
            finishPendingCaptureRequest(requestID: requestID, sessionID: sessionID, result: .success(payload))
        case let .screenCaptureError(requestID, reason, message):
            let error: PadCaptureClientError = reason == .permissionDenied
                ? .permissionDenied(message)
                : .failed(reason, message)
            finishPendingCaptureRequest(requestID: requestID, sessionID: sessionID, result: .failure(error))
        case let .screenCaptureCommitResult(requestID, ok, message, extractedText, exportedImage):
            finishPendingCaptureCommit(
                requestID: requestID,
                sessionID: sessionID,
                outcome: PadCaptureCommitOutcome(
                    ok: ok,
                    message: message,
                    extractedText: extractedText,
                    exportedImage: exportedImage
                )
            )
        case let .reminderOffer(request, service, key):
            if supportsBluetoothReminders { onReminderOffer?(request, service, key) }
        case let .reminderStop(service):
            onReminderStop?(service)
        case let .dialogState(request, prompt):
            guard request == dialogRequest else { return }
            dialogRequest = nil
            guard let prompt, prompt.bundleID == hostFrontmostBundleID, prompt.id != ignoredDialog,
                  pendingApprovalRequest == nil else {
                dialogPrompt = nil
                return
            }
            dialogPrompt = prompt
        case let .smartActionFailed(message):
            smartActionError = message
        case .composerFocusFailed:
            composerFocusFailed = true
        case let .focusNavState(state):
            focusNavState = state
            if state.boundaryHit == true {
                focusBoundaryTick &+= 1
            }
        case let .pasteResult(requestID, ok, message):
            finishPendingPaste(requestID: requestID, sessionID: sessionID, ok: ok, message: message)
        case let .approvalRequest(requestID, title, detail, requireBiometric):
            guard isConnected else { return }
            let hostName = if case let .connected(name) = connectionState { name } else { lastConnectedHostName ?? "Mac" }
            pendingApprovalRequest = PadPendingApprovalRequest(
                id: requestID,
                sessionID: sessionID,
                hostName: hostName,
                title: title,
                detail: detail,
                requireBiometric: requireBiometric
            )
        case let .approvalCancelled(requestID, _):
            if let pending = pendingApprovalRequest,
               pending.id == requestID,
               pending.sessionID == sessionID {
                pendingApprovalRequest = nil
            }
        default:
            break
        }
    }

    private func finishPendingPaste(requestID: String, sessionID: UUID, ok: Bool, message: String?) {
        guard let pending = pendingPasteRequests[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingPasteRequests.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(ok, message)
    }

    private func failPendingPastes(for sessionID: UUID, message: String) {
        let matchingIDs = pendingPasteRequests.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in matchingIDs {
            guard let pending = pendingPasteRequests.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(false, message)
        }
    }

    private func finishPendingCaptureRequest(
        requestID: String,
        sessionID: UUID,
        result: Result<PadCaptureFramePayload, PadCaptureClientError>
    ) {
        guard let pending = pendingCaptureRequests[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingCaptureRequests.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(result)
    }

    private func finishPendingCaptureCommit(
        requestID: String,
        sessionID: UUID,
        outcome: PadCaptureCommitOutcome
    ) {
        guard let pending = pendingCaptureCommits[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingCaptureCommits.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(outcome)
    }

    private func failPendingCaptures(for sessionID: UUID) {
        let reqIDs = pendingCaptureRequests.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in reqIDs {
            guard let pending = pendingCaptureRequests.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(.failure(.disconnected))
        }
        let commitIDs = pendingCaptureCommits.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in commitIDs {
            guard let pending = pendingCaptureCommits.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(PadCaptureCommitOutcome(ok: false, message: "连接已断开"))
        }
    }

    private func rememberHost(_ name: String) {
        lastConnectedHostName = name
        defaults.set(name, forKey: Self.lastHostNameKey)
    }

    private var canAutoReconnect: Bool {
        guard connection == nil else { return false }
        switch connectionState {
        case .disconnected, .failed:
            return true
        case .connecting, .awaitingApproval, .connected:
            return false
        }
    }

    private func cancelScheduledReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
    }

    private func handleDiscoveryFailure(issue: PadNetworkIssue, browser current: any PadDiscoveryBrowser) {
        // Discovery failures must never disturb an already-healthy active connection,
        // but stale results must be cleared so reconnect waits for fresh discovery.
        discoveredHosts = []
        browser = nil
        current.cancel()

        if issue.kind == .transientReset {
            consecutiveTransientDiscoveryFailures += 1
            if consecutiveTransientDiscoveryFailures == 1 {
                discoveryError = nil
                discoveryIssue = nil
                scheduleBrowserRetryIfNeeded(delay: min(browserRetryInterval, transientBrowserRetryInterval))
                return
            }
            discoveryIssue = issue
            discoveryError = issue.technicalDetail
            scheduleBrowserRetryIfNeeded()
        } else {
            consecutiveTransientDiscoveryFailures = 0
            discoveryIssue = issue
            discoveryError = issue.technicalDetail
            scheduleBrowserRetryIfNeeded()
        }
    }

    private func scheduleBrowserRetryIfNeeded(delay: TimeInterval? = nil) {
        guard isBrowsingDesired, browser == nil, browserRetryTask == nil else { return }
        let interval = delay ?? browserRetryInterval
        browserRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(interval))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.isBrowsingDesired else { return }
            self.browserRetryTask = nil
            self.startBrowsing()
        }
    }

    private func attemptAutoReconnectIfNeeded() {
        let targetHostName = intendedHostName ?? lastConnectedHostName
        guard autoReconnectEnabled, !userDisconnected, !suppressAutoReconnect, canAutoReconnect,
              let targetHostName,
              let match = discoveredHosts.first(where: { $0.name == targetHostName }) else {
            cancelScheduledReconnect()
            return
        }
        let currentTime = now()
        if let lastAttempt = lastAutoReconnectAttempt {
            let remaining = autoReconnectInterval - currentTime.timeIntervalSince(lastAttempt)
            if remaining > 0 {
                guard reconnectTask == nil else { return }
                reconnectTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(remaining))
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.reconnectTask = nil
                    self.attemptAutoReconnectIfNeeded()
                }
                return
            }
        }
        cancelScheduledReconnect()
        lastAutoReconnectAttempt = currentTime
        beginConnection(to: match)
    }

    // MARK: - On-Demand Focus Navigation

    public func startFocusNavigation() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavStart)
    }

    public func stopFocusNavigation() {
        focusNavState = .inactive
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavStop)
    }

    public func refreshFocusNavigation() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavRefresh)
    }

    public func moveFocus(_ direction: PadFocusDirection) {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavMove(direction: direction))
    }

    public func jumpFocusToInput() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavJumpToInput)
    }

    public func activateFocusedElement() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavActivate)
    }

    #if DEBUG
    /// Populates a purely local preview connection state for Simulator screenshot capture.
    public func applyPreviewState(
        hostName: String,
        appName: String,
        bundleIdentifier: String?,
        iconPNG: Data?,
        supportsExtendedKeys: Bool = true,
        supportsScreenCapture: Bool = true,
        supportsLiveView: Bool = true
    ) {
        stopBrowsing()
        cancelScheduledReconnect()
        userDisconnected = true
        suppressAutoReconnect = true
        activeSessionID = UUID()
        connectionState = .connected(hostName: hostName)
        lastConnectedHostName = hostName
        hostFrontmostApp = appName
        hostFrontmostBundleID = bundleIdentifier
        hostAppIcon = iconPNG
        self.supportsExtendedKeys = supportsExtendedKeys
        self.supportsScreenCapture = supportsScreenCapture
        self.supportsLiveView = supportsLiveView
        self.supportsAppSwitcher = true
        self.supportsMediaKeys = true
        self.supportsImagePaste = true
        pendingApprovalRequest = nil
        connectionIssue = nil
        discoveryIssue = nil
    }
    #endif
}
