import Foundation
import Network
import Observation
import PadControlTransport
import PadMotionTransport
import PadProtocol

/// Represents a Mac or Windows host discovered on the local network or over AWDL.
public struct PadDiscoveredHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let endpoint: NWEndpoint
    public let platform: String?
    public let prefersPeerToPeer: Bool

    public var isWindows: Bool {
        platform?.lowercased() == "windows"
    }

    public init(
        name: String,
        endpoint: NWEndpoint,
        platform: String? = nil,
        prefersPeerToPeer: Bool = false
    ) {
        self.id = name
        self.name = name
        self.endpoint = endpoint
        self.platform = platform
        self.prefersPeerToPeer = prefersPeerToPeer
    }
}

private func clientLinkInfo(from path: NWPath?, peerToPeerEnabled: Bool) -> PadLinkInfo? {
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
    case waitingIssue(PadNetworkIssue)
    case failed(String)
    case failedIssue(PadNetworkIssue)
    case cancelled
}

/// Callbacks are passed once into `start(...)` so network-queue handlers never share mutable
/// callback properties with main-actor teardown.
protocol PadClientTransport: AnyObject, Sendable {
    var remoteHost: NWEndpoint.Host? { get }
    var linkInfo: PadLinkInfo? { get }
    func setPathUpdateHandler(_ handler: (@Sendable (PadLinkInfo?) -> Void)?)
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
    var linkInfo: PadLinkInfo? { nil }
    func setPathUpdateHandler(_ handler: (@Sendable (PadLinkInfo?) -> Void)?) {}
}

protocol PadDiscoveryBrowser: AnyObject, Sendable {
    func start(
        queue: DispatchQueue,
        onResultsChange: @escaping @Sendable ([PadDiscoveredHost]) -> Void,
        onStateChange: @escaping @Sendable (PadDiscoveryState) -> Void
    )
    func cancel()
}

final class NWPadClientTransport: PadClientTransport, @unchecked Sendable {
    var remoteHost: NWEndpoint.Host? {
        guard case let .hostPort(host, _) = connection.currentPath?.remoteEndpoint else { return nil }
        return host
    }

    var linkInfo: PadLinkInfo? {
        clientLinkInfo(from: connection.currentPath, peerToPeerEnabled: includePeerToPeer)
    }

    private let connection: NWConnection
    private let includePeerToPeer: Bool

    init(endpoint: NWEndpoint, includePeerToPeer: Bool) {
        self.includePeerToPeer = includePeerToPeer
        let parameters = NWParameters.tcp
        parameters.serviceClass = .responsiveData
        parameters.includePeerToPeer = includePeerToPeer
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        parameters.defaultProtocolStack.transportProtocol = tcpOptions
        self.connection = NWConnection(to: endpoint, using: parameters)
    }

    func setPathUpdateHandler(_ handler: (@Sendable (PadLinkInfo?) -> Void)?) {
        guard let handler else {
            connection.pathUpdateHandler = nil
            return
        }
        let p2p = includePeerToPeer
        connection.pathUpdateHandler = { path in
            handler(clientLinkInfo(from: path, peerToPeerEnabled: p2p))
        }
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
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: PadServiceConstants.bonjourTCPType, domain: nil)
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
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
                    var platform: String?
                    if case let .bonjour(txt) = result.metadata,
                       let os = txt["os"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                       !os.isEmpty {
                        platform = os
                    }
                    let hasInfrastructure = result.interfaces.contains {
                        let lower = $0.name.lowercased()
                        return !lower.hasPrefix("awdl") && !lower.hasPrefix("llw")
                    }
                    let prefersPeerToPeer = !result.interfaces.isEmpty && !hasInfrastructure
                    return PadDiscoveredHost(
                        name: name,
                        endpoint: result.endpoint,
                        platform: platform,
                        prefersPeerToPeer: prefersPeerToPeer
                    )
                }
                return nil
            }.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return ($0.prefersPeerToPeer ? 1 : 0) < ($1.prefersPeerToPeer ? 1 : 0)
            }
            onResultsChange(hosts)
        }
        browser.stateUpdateHandler = { state in
            switch state {
            case .ready:
                onStateChange(.ready)
            case let .waiting(error):
                onStateChange(.waitingIssue(PadNetworkIssue.from(nwError: error, isDiscovery: true)))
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
    public private(set) var isRefreshingDiscovery = false
    public private(set) var discoveryRefreshRevision: UInt64 = 0
    public private(set) var linkInfo: PadLinkInfo?
    public private(set) var isBrowsingPausedForLink = false
    public internal(set) var connectionState: PadConnectionState = .disconnected
    public private(set) var isControlChannelEncrypted = false
    public private(set) var discoveryError: String?
    public internal(set) var discoveryIssue: PadNetworkIssue?
    public internal(set) var connectionIssue: PadNetworkIssue?
    public internal(set) var supportsExtendedKeys = false
    public internal(set) var supportsFilePaste = false
    public internal(set) var supportsImagePaste = false
    public internal(set) var supportsMediaKeys = false
    public internal(set) var supportsScreenCapture = false
    public internal(set) var supportsPhoneMicrophone = false
    public var microphoneError: String?
    var microphoneID: UUID?
    public var phoneMicrophoneActive: Bool { microphoneID != nil }
    public internal(set) var phoneMicrophoneRecording = false
    @ObservationIgnored var microphoneWire: MicrophoneWire?
    @ObservationIgnored var microphoneChannel: MicrophoneWire.Channel?
    @ObservationIgnored var pendingAudioPackets = 0
    @ObservationIgnored var microphoneTimer: Task<Void, Never>?

    #if os(iOS)
    @ObservationIgnored let capture = PhoneCapture()
    #endif

    public internal(set) var voiceInputActive = false
    public internal(set) var voiceInput: PadVoiceInput?
    public internal(set) var supportsComposerFocus = false
    public private(set) var supportsSleepControl = false
    public private(set) var supportsWakeDisplay = false
    public internal(set) var supportsBluetoothReminders = false
    @ObservationIgnored public var onReminderOffer: (@MainActor (UUID, UUID, Data) -> Void)?
    @ObservationIgnored public var onReminderStop: (@MainActor (UUID) -> Void)?
    public internal(set) var supportsDialogPrompts = false
    public internal(set) var dialogPrompt: PadDialogPrompt?
    @ObservationIgnored var dialogObserver: UUID?
    @ObservationIgnored var dialogRequest: UUID?
    @ObservationIgnored var ignoredDialog: UUID?
    public internal(set) var supportsSmartAction = false
    public internal(set) var smartActionError: String?
    public internal(set) var composerFocusFailed = false
    public internal(set) var supportsBracketKeys = false
    public internal(set) var supportsLiveView = false
    public internal(set) var supportsAppSwitcher = false
    public internal(set) var supportsFocusNavigation = false
    public internal(set) var focusNavState: PadFocusNavState = .inactive
    public internal(set) var focusBoundaryTick: UInt64 = 0
    public let codexBrowser = PadCodexBrowser()
    public internal(set) var supportsCodexSelection = false
    public internal(set) var supportsCodexArchive = false
    public internal(set) var supportsCodexThreads = false
    public internal(set) var runningApps: [PadRunningApp] = []
    public internal(set) var isLoadingRunningApps = false
    public internal(set) var liveViewState: PadLiveViewClientState = .idle
    public internal(set) var liveViewTargets: [PadLiveViewTargetItem] = []
    public internal(set) var liveViewTargetsError: String?
    public internal(set) var liveViewStats = PadLiveViewStats()
    public internal(set) var activeLiveViewStreamID: String?
    @ObservationIgnored public let liveViewSink = PadLiveViewVideoSink()
    public internal(set) var hostAppIcon: Data?
    public internal(set) var hostFrontmostApp: String?
    public internal(set) var hostFrontmostBundleID: String?
    public private(set) var savedHosts: [PadSavedHost]
    public var layoutHostID: UUID? {
        savedHosts.first { $0.name == lastConnectedHostName }?.id
    }
    public var isConnectedHostWindows: Bool {
        if PadActionVisuals.isWindowsBundleID(hostFrontmostBundleID) { return true }
        guard case let .connected(name) = connectionState else { return false }
        if savedHosts.first(where: { $0.name == name })?.isWindows == true { return true }
        return discoveredHosts.first(where: { $0.name == name })?.isWindows == true
    }
    public internal(set) var lastConnectedHostName: String?
    public internal(set) var activeSessionID: UUID?
    public internal(set) var pendingApprovalRequest: PadPendingApprovalRequest?
    public let clientID: String
    public var autoReconnectEnabled = true

    public var deviceShortCode: String {
        PadDeviceIdentity.shortCode(for: clientID)
    }

    enum TerminationReason {
        case userInitiated
        case switchingHost
        case transportLost(errorMessage: String?, issue: PadNetworkIssue? = nil)
        case rejectedOrIncompatible(message: String)
    }

    struct PendingPasteRequest {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (Bool, String?) -> Void
    }

    struct PendingCaptureRequest {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (Result<PadCaptureFramePayload, PadCaptureClientError>) -> Void
    }

    struct PendingCaptureCommit {
        let sessionID: UUID
        let timeoutTask: Task<Void, Never>
        let completion: @MainActor (PadCaptureCommitOutcome) -> Void
    }

    @ObservationIgnored private let clientName: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "fun.yunle.pad.client", qos: .userInteractive)
    @ObservationIgnored let identity: ControlIdentity
    @ObservationIgnored private var pendingHandshake: ControlHandshake?
    @ObservationIgnored private var controlChannel: ControlChannel?
    public var motionTiming: MotionTimingReport? { motionSender?.timing.report() }
    public var usingMotionUDP: Bool { motionSender?.active == true }
    @ObservationIgnored var motionSender: MotionSender?
    @ObservationIgnored var outstandingMoves = 0
    @ObservationIgnored var pendingMove: (dx: Double, dy: Double)?
    @ObservationIgnored private let transportFactory: @Sendable (PadDiscoveredHost) -> any PadClientTransport
    @ObservationIgnored private let browserFactory: @Sendable () -> any PadDiscoveryBrowser
    @ObservationIgnored private let autoReconnectInterval: TimeInterval
    @ObservationIgnored private let browserRetryInterval: TimeInterval
    @ObservationIgnored private let transientBrowserRetryInterval: TimeInterval
    @ObservationIgnored private let discoveryRefreshDuration: Duration
    @ObservationIgnored private let keepBrowsingWhileConnected: Bool
    @ObservationIgnored private let lanFallbackTimeout: Duration
    @ObservationIgnored let pasteAckTimeout: Duration
    @ObservationIgnored private let now: @Sendable () -> Date

    @ObservationIgnored private var browser: (any PadDiscoveryBrowser)?
    @ObservationIgnored private var isBrowsingDesired = false
    @ObservationIgnored private var isHostPickerOpen = false
    @ObservationIgnored private var browserRetryTask: Task<Void, Never>?
    @ObservationIgnored private var discoveryRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var lanFallbackTask: Task<Void, Never>?
    @ObservationIgnored private var activeConnectionReachedReady = false
    @ObservationIgnored private var activeConnectionUsedPeerToPeer = false
    @ObservationIgnored private var consecutiveTransientDiscoveryFailures = 0
    @ObservationIgnored var connection: (any PadClientTransport)?
    @ObservationIgnored private var connectingHostName: String?
    @ObservationIgnored private var intendedHostName: String?
    @ObservationIgnored private var frameBuffer = PadFrameBuffer()
    @ObservationIgnored private var connectingDirectEndpoint: (host: String, port: UInt16)?
    @ObservationIgnored private var connectingHostPlatform: String?
    @ObservationIgnored var userDisconnected = false
    @ObservationIgnored var suppressAutoReconnect = false
    @ObservationIgnored private var lastAutoReconnectAttempt: Date?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored var pendingPasteRequests: [String: PendingPasteRequest] = [:]
    @ObservationIgnored var pendingCaptureRequests: [String: PendingCaptureRequest] = [:]
    @ObservationIgnored var pendingCaptureCommits: [String: PendingCaptureCommit] = [:]

    typealias LiveViewReceiverFactory = @Sendable (
        _ streamID: String,
        _ host: NWEndpoint.Host,
        _ port: NWEndpoint.Port,
        _ key: Data,
        _ sink: PadLiveViewVideoSink,
        _ sinkGeneration: UInt64,
        _ includePeerToPeer: Bool,
        _ onFirstFrameReady: @escaping @Sendable () -> Void,
        _ onRequestKeyframe: @escaping @Sendable () -> Void,
        _ onStats: @escaping @Sendable (PadLiveViewStats) -> Void,
        _ onDisconnect: @escaping @Sendable (String?) -> Void
    ) -> any PadLiveViewReceiving

    @ObservationIgnored var liveViewReceiver: (any PadLiveViewReceiving)?
    @ObservationIgnored var pendingLiveViewStartRequestID: String?
    @ObservationIgnored var pendingLiveViewTargetsRequestID: String?
    @ObservationIgnored var pendingRunningAppsRequestID: String?
    @ObservationIgnored var lastLiveViewMetadata: PadLiveViewMetadata?
    @ObservationIgnored let liveViewReceiverFactory: LiveViewReceiverFactory

    @ObservationIgnored var sceneActive = true
    @ObservationIgnored var probeID: UUID?
    @ObservationIgnored private var probeTimeout: Task<Void, Never>?
    @ObservationIgnored var liveConfig: PadLiveViewConfig?
    @ObservationIgnored var pendingLiveResume: (config: PadLiveViewConfig, prompt: Bool)?

    public convenience init(clientName: String = "iPhone", defaults: UserDefaults = .standard) {
        let resolvedID: String
        if let savedID = defaults.string(forKey: Self.clientIDKey),
           !savedID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedID = savedID
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: Self.clientIDKey)
            resolvedID = generated
        }
        self.init(
            clientName: clientName,
            defaults: defaults,
            transportFactory: { NWPadClientTransport(endpoint: $0.endpoint, includePeerToPeer: $0.prefersPeerToPeer) },
            browserFactory: { NWPadDiscoveryBrowser() },
            autoReconnectInterval: 2.0,
            browserRetryInterval: 2.0,
            transientBrowserRetryInterval: 0.2,
            pasteAckTimeout: .seconds(5),
            now: { Date() },
            identity: ControlIdentity.loadOrCreate(clientID: resolvedID),
            discoveryRefreshDuration: .milliseconds(1800),
            keepBrowsingWhileConnected: false,
            lanFallbackTimeout: .milliseconds(700)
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
        identity: ControlIdentity = ControlIdentity(),
        liveViewReceiverFactory: @escaping LiveViewReceiverFactory = { streamID, host, port, key, sink, sinkGeneration, includePeerToPeer, onFirstFrameReady, onRequestKeyframe, onStats, onDisconnect in
            LiveViewReceiver(
                streamID: streamID,
                host: host,
                port: port,
                key: key,
                sink: sink,
                sinkGeneration: sinkGeneration,
                includePeerToPeer: includePeerToPeer,
                onFirstFrameReady: onFirstFrameReady,
                onRequestKeyframe: onRequestKeyframe,
                onStats: onStats,
                onDisconnect: onDisconnect
            )
        },
        discoveryRefreshDuration: Duration = .milliseconds(1800),
        keepBrowsingWhileConnected: Bool = true,
        lanFallbackTimeout: Duration = .milliseconds(700)
    ) {
        self.clientName = clientName
        self.defaults = defaults
        self.transportFactory = transportFactory
        self.browserFactory = browserFactory
        self.autoReconnectInterval = autoReconnectInterval
        self.browserRetryInterval = browserRetryInterval
        self.transientBrowserRetryInterval = transientBrowserRetryInterval
        self.discoveryRefreshDuration = discoveryRefreshDuration
        self.keepBrowsingWhileConnected = keepBrowsingWhileConnected
        self.lanFallbackTimeout = lanFallbackTimeout
        self.pasteAckTimeout = pasteAckTimeout
        self.now = now
        self.identity = identity
        self.liveViewReceiverFactory = liveViewReceiverFactory
        let lastName = defaults.string(forKey: Self.lastHostNameKey)
        self.lastConnectedHostName = lastName
        self.savedHosts = PadSavedHost.load(from: defaults, lastName: lastName)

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
        standaloneWakeTask?.cancel()
        wakeTask?.cancel()
        probeTimeout?.cancel()
        reconnectTask?.cancel()
        browserRetryTask?.cancel()
        discoveryRefreshTask?.cancel()
        lanFallbackTask?.cancel()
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
                    // Bonjour may report the same instance on Wi-Fi and AWDL.
                    var seen = Set<String>()
                    self.discoveredHosts = hosts.filter { seen.insert($0.name).inserted }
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
                    case let .waitingIssue(issue):
                        self.discoveredHosts = []
                        if issue.kind != .transientReset {
                            self.discoveryIssue = issue
                            self.discoveryError = issue.technicalDetail
                            self.finishDiscoveryRefresh()
                        }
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

    /// Pauses background discovery while connected over a non-AWDL link and the host picker is closed.
    public func setHostPickerOpen(_ open: Bool) {
        isHostPickerOpen = open
        updateBrowsingPolicyForConnection()
    }

    private func updateBrowsingPolicyForConnection() {
        guard !keepBrowsingWhileConnected else { return }
        let shouldPause = isConnected
            && !isHostPickerOpen
            && !isRefreshingDiscovery
            && (linkInfo?.medium.requiresPeerToPeer != true)
        if shouldPause {
            browserRetryTask?.cancel()
            browserRetryTask = nil
            let activeBrowser = browser
            browser = nil
            isBrowsingPausedForLink = true
            activeBrowser?.cancel()
        } else if isBrowsingPausedForLink {
            isBrowsingPausedForLink = false
            if sceneActive {
                startBrowsing()
            }
        }
    }

    private func finishDiscoveryRefresh() {
        discoveryRefreshTask?.cancel()
        discoveryRefreshTask = nil
        isRefreshingDiscovery = false
        updateBrowsingPolicyForConnection()
    }

    public func stopBrowsing() {
        finishDiscoveryRefresh()
        isBrowsingDesired = false
        isBrowsingPausedForLink = false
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
        discoveryRefreshRevision &+= 1
        isRefreshingDiscovery = true
        let revision = discoveryRefreshRevision
        let duration = discoveryRefreshDuration
        discoveryRefreshTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.discoveryRefreshRevision == revision else { return }
            self.isRefreshingDiscovery = false
            self.discoveryRefreshTask = nil
            self.updateBrowsingPolicyForConnection()
        }
        startBrowsing()
        attemptAutoReconnectIfNeeded()
    }

    /// Triggers a fresh discovery pass and awaits completion of its active scan window.
    public func refreshDiscovery() async {
        retryDiscovery()
        await discoveryRefreshTask?.value
    }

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

    public func handleScenePhaseActive() {
        sceneActive = true
        if !isBrowsingPausedForLink {
            startBrowsing()
        }
        updateBrowsingPolicyForConnection()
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

    public private(set) var standaloneWakeID: UUID?
    public private(set) var standaloneWakeNotice: String?
    @ObservationIgnored private var standaloneWakeTask: Task<Void, Never>?

    /// Resolve a single saved service without changing control sessions or reconnect intent.
    public func wakeOnly(_ host: PadSavedHost) {
        guard savedHosts.contains(host), standaloneWakeID == nil, wakeAttempt == nil,
              pendingApprovalRequest == nil else { return }
        if isConnected, host.id == layoutHostID {
            if supportsWakeDisplay { send(.wakeDisplay) }
            return
        }
        // Discovery triggered by a wake-only request must not reconnect this Mac.
        if canAutoReconnect, (intendedHostName ?? lastConnectedHostName) == host.name {
            cancelScheduledReconnect()
            userDisconnected = true
        }
        standaloneWakeID = host.id
        standaloneWakeNotice = nil
        standaloneWakeTask = Task { @MainActor [weak self, networkWake] in
            defer {
                if self?.standaloneWakeID == host.id {
                    self?.standaloneWakeID = nil
                    self?.standaloneWakeTask = nil
                }
            }
            do {
                try await networkWake(host.name)
                if !Task.isCancelled {
                    self?.standaloneWakeNotice = "已请求唤醒 \(host.name)，实际状态以设备列表为准。"
                }
            } catch {
                if !Task.isCancelled { self?.standaloneWakeNotice = "无法请求唤醒 \(host.name)，请检查局域网连接。" }
            }
        }
    }

    public private(set) var wakeTargetName: String?
    public private(set) var wakeAttempt: Int?
    public private(set) var wakeError: String?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var wakeDisplaySession: UUID?
    @ObservationIgnored var networkWake: @MainActor (String) async throws -> Void = requestNetworkWake

    public var canWakeMac: Bool {
        guard wakeAttempt == nil, pendingApprovalRequest == nil else { return false }
        switch connectionState {
        case .connected: return supportsWakeDisplay
        case .connecting(let name): return name == lastConnectedHostName
        case .disconnected, .failed: return lastConnectedHostName != nil
        case .awaitingApproval: return false
        }
    }

    public func wakeMac() {
        guard canWakeMac else { return }
        if isConnected {
            send(.wakeDisplay)
            return
        }
        guard let host = savedHosts.first(where: { $0.name == lastConnectedHostName }) else { return }
        wakeAndConnect(to: host)
    }

    public func wakeAndConnect(to host: PadSavedHost) {
        guard savedHosts.contains(host), pendingApprovalRequest == nil else { return }
        if isConnected, host.id == layoutHostID {
            if supportsWakeDisplay { send(.wakeDisplay) }
            return
        }
        cancelWake()
        if standaloneWakeID == host.id { standaloneWakeTask?.cancel() }
        let name = host.name
        wakeTargetName = name
        pendingLiveResume = nil
        wakeAttempt = 1
        startBrowsing()
        startWakeAttempt(name, attempt: 1)
        wakeTask = Task { @MainActor [weak self, networkWake] in
            for attempt in 1...3 {
                guard !Task.isCancelled else { return }
                if attempt > 1 { self?.startWakeAttempt(name, attempt: attempt) }
                do {
                    try await networkWake(name)
                } catch {
                    guard !Task.isCancelled else { return }
                    // A resolver failure must not abort a working TCP connection.
                    try? await Task.sleep(for: .seconds(8))
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.disconnect()
            self.wakeError = "未能连接到 \(name)。请检查同一局域网和 Mac 的「唤醒以供网络访问」设置。"
        }
    }

    private func startWakeAttempt(_ name: String, attempt: Int) {
        wakeAttempt = attempt
        let host = discoveredHosts.first { $0.name == name } ?? PadDiscoveredHost(
            name: name, endpoint: .service(name: name, type: PadServiceConstants.bonjourTCPType,
                                         domain: "local.", interface: nil)
        )
        beginConnection(to: host)
    }

    private func cancelWake() {
        wakeTask?.cancel()
        wakeTask = nil
        wakeTargetName = nil
        wakeAttempt = nil
        wakeDisplaySession = nil
        wakeError = nil
    }

    public func forget(_ host: PadSavedHost) {
        guard savedHosts.contains(host) else { return }
        if standaloneWakeID == host.id { standaloneWakeTask?.cancel() }
        standaloneWakeNotice = nil
        if intendedHostName == host.name || wakeTargetName == host.name { disconnect() }
        if lastConnectedHostName == host.name {
            lastConnectedHostName = nil
            defaults.removeObject(forKey: Self.lastHostNameKey)
        }
        savedHosts.removeAll { $0.id == host.id }
        PadSavedHost.save(savedHosts, to: defaults)
    }

    public func clearRememberedHost() {
        if let host = savedHosts.first(where: { $0.name == lastConnectedHostName }) { forget(host) }
    }

    public func connect(to host: PadDiscoveredHost) {
        cancelWake()
        pendingLiveResume = nil
        beginConnection(to: host, directEndpoint: nil)
    }

    public func connectDirect(host: String, port: UInt16, displayName: String? = nil) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            return
        }
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmedName.isEmpty ? "\(trimmedHost):\(port)" : trimmedName
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(trimmedHost), port: nwPort)
        cancelWake()
        pendingLiveResume = nil
        beginConnection(
            to: PadDiscoveredHost(name: resolvedName, endpoint: endpoint),
            directEndpoint: (host: trimmedHost, port: port)
        )
    }

    public func connect(toSaved host: PadSavedHost) {
        if let directHost = host.directHost, let directPort = host.directPort, host.isDirect {
            connectDirect(host: directHost, port: directPort, displayName: host.name)
        } else if let live = discoveredHosts.first(where: { $0.name == host.name }) {
            connect(to: live)
        }
    }

    private func beginConnection(
        to host: PadDiscoveredHost,
        directEndpoint: (host: String, port: UInt16)? = nil,
        forcePeerToPeer: Bool = false
    ) {
        userDisconnected = false
        suppressAutoReconnect = false
        intendedHostName = host.name
        terminateConnection(reason: .switchingHost, expectedSessionID: activeSessionID)

        let usePeerToPeer = forcePeerToPeer || host.prefersPeerToPeer
        let attemptHost = PadDiscoveredHost(
            name: host.name,
            endpoint: host.endpoint,
            platform: host.platform,
            prefersPeerToPeer: usePeerToPeer
        )

        let sessionID = UUID()
        let transport = transportFactory(attemptHost)
        self.activeSessionID = sessionID
        self.connection = transport
        self.connectingHostName = host.name
        self.connectingDirectEndpoint = directEndpoint
        self.connectingHostPlatform = host.platform ?? savedHosts.first(where: { $0.name == host.name })?.platform
        self.frameBuffer = PadFrameBuffer()
        self.connectionIssue = nil
        self.linkInfo = nil
        self.activeConnectionReachedReady = false
        self.activeConnectionUsedPeerToPeer = usePeerToPeer
        self.connectionState = .connecting(hostName: host.name)

        transport.setPathUpdateHandler { [weak self] info in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.linkInfo = info
                self.updateBrowsingPolicyForConnection()
            }
        }

        if !usePeerToPeer {
            let timeout = lanFallbackTimeout
            lanFallbackTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.activeSessionID == sessionID,
                      !self.activeConnectionReachedReady else { return }
                self.beginConnection(to: host, directEndpoint: directEndpoint, forcePeerToPeer: true)
            }
        }

        transport.start(queue: networkQueue) { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                switch state {
                case .preparing:
                    break
                case .ready:
                    guard let activeTransport = self.connection else { return }
                    self.activeConnectionReachedReady = true
                    self.lanFallbackTask?.cancel()
                    self.lanFallbackTask = nil
                    self.linkInfo = activeTransport.linkInfo
                    let handshake = ControlHandshake()
                    self.pendingHandshake = handshake
                    let hello = PadCommand.hello(
                        clientID: self.clientID,
                        clientName: self.clientName,
                        protocolVersion: PadServiceConstants.protocolVersion,
                        motionV1: true,
                        identityPublicKey: self.identity.publicKey,
                        ephemeralPublicKey: handshake.publicKey
                    )
                    _ = self.sendRaw(hello, sessionID: sessionID)
                    self.receiveLoop(on: activeTransport, sessionID: sessionID)
                case let .failed(message):
                    let issue = PadNetworkIssue.from(message: message, isDiscovery: false)
                    if !self.activeConnectionReachedReady,
                       !self.activeConnectionUsedPeerToPeer,
                       issue.kind != .localNetworkDenied,
                       issue.kind != .transientReset {
                        self.lanFallbackTask?.cancel()
                        self.lanFallbackTask = nil
                        self.beginConnection(to: host, directEndpoint: directEndpoint, forcePeerToPeer: true)
                        return
                    }
                    self.terminateConnection(
                        reason: .transportLost(errorMessage: message, issue: issue),
                        expectedSessionID: sessionID
                    )
                case let .failedIssue(issue):
                    if !self.activeConnectionReachedReady,
                       !self.activeConnectionUsedPeerToPeer,
                       issue.kind != .localNetworkDenied,
                       issue.kind != .transientReset {
                        self.lanFallbackTask?.cancel()
                        self.lanFallbackTask = nil
                        self.beginConnection(to: host, directEndpoint: directEndpoint, forcePeerToPeer: true)
                        return
                    }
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
        cancelWake()
        terminateConnection(reason: .userInitiated, expectedSessionID: activeSessionID)
    }

    // MARK: - Framing & Encryption

    func encodeCommandFrame(_ command: PadCommand) throws -> Data {
        if controlChannel != nil {
            return try controlChannel!.sealFrame(command)
        }
        return try PadFrameCodec.encode(command)
    }

    func encodeOrderedCommand(_ command: PadCommand) throws -> Data {
        switch command {
        case .motionSync, .motionStart:
            return try encodeCommandFrame(command)
        default:
            if let motionSender {
                return try motionSender.ordered(command, encode: encodeCommandFrame)
            }
            return try encodeCommandFrame(command)
        }
    }

    func flushPendingMove(sessionID: UUID) {
        guard let move = pendingMove else { return }
        pendingMove = nil
        _ = sendRaw(.pointerDelta(dx: move.dx, dy: move.dy), sessionID: sessionID)
    }

    @discardableResult
    func sendRaw(_ command: PadCommand, sessionID: UUID) -> Bool {
        guard activeSessionID == sessionID,
              let transport = connection else {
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
        guard let payload = try? encodeOrderedCommand(command) else {
            if isMove { outstandingMoves -= 1 }
            return false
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

    func terminateConnection(reason: TerminationReason, expectedSessionID: UUID?) {
        if let expectedSessionID, activeSessionID != expectedSessionID {
            return
        }

        cancelProbe()
        lanFallbackTask?.cancel()
        lanFallbackTask = nil
        activeConnectionReachedReady = false
        activeConnectionUsedPeerToPeer = false
        linkInfo = nil
        // Never carry a permission prompt across sessions.
        pendingLiveResume?.prompt = false
        liveConfig = nil
        let previousConnection = connection
        previousConnection?.setPathUpdateHandler(nil)
        let previousSessionID = activeSessionID
        connection = nil
        pendingHandshake = nil
        controlChannel = nil
        isControlChannelEncrypted = false
        motionSender?.stop()
        motionSender = nil
        outstandingMoves = 0
        pendingMove = nil
        activeSessionID = nil
        connectingHostName = nil
        connectingDirectEndpoint = nil
        supportsExtendedKeys = false
        supportsFilePaste = false
        supportsImagePaste = false
        supportsMediaKeys = false
        supportsScreenCapture = false
        supportsPhoneMicrophone = false
        stopPhoneMicrophone()
        voiceInputActive = false
        voiceInput = nil
        supportsComposerFocus = false
        wakeDisplaySession = nil
        supportsSleepControl = false
        supportsWakeDisplay = false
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
            cancelWake()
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
        if isBrowsingPausedForLink {
            isBrowsingPausedForLink = false
            if sceneActive {
                startBrowsing()
            }
        }
    }

    private func receiveLoop(on transport: any PadClientTransport, sessionID: UUID) {
        // Only capture `weak self` and `sessionID` (never strong `transport`) so callbacks cannot create retain cycles.
        transport.receive { [weak self] data, isComplete, errorMessage in
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                if let data, !data.isEmpty {
                    self.frameBuffer.appendBytes(data)
                    do {
                        while true {
                            let isEncrypted = self.controlChannel != nil
                            let maxLength = isEncrypted
                                ? PadServiceConstants.maxFrameSize + ControlChannel.overheadBytes
                                : PadServiceConstants.maxFrameSize
                            guard let raw = try self.frameBuffer.nextRawPayload(maxLength: maxLength) else {
                                break
                            }
                            let command: PadCommand
                            if isEncrypted {
                                command = try self.controlChannel!.openPayload(raw)
                            } else {
                                command = try PadFrameCodec.decodePayload(raw)
                            }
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

    private func handleIncoming(_ command: PadCommand, sessionID: UUID) {
        switch command {
        case let .microphoneStop(id, error):
            guard id == microphoneID else { return }
            stopPhoneMicrophone(notify: false)
            microphoneError = error
        case let .microphoneReady(id, peer):
            handleMicrophoneReady(id: id, peer: peer)
        case let .motionOffer(port, key):
            guard isConnected, motionSender == nil, key.count == 32, port > 0,
                  let host = (connection as? NWPadClientTransport)?.remoteHost,
                  let endpointPort = NWEndpoint.Port(rawValue: port) else { return }
            motionSender = MotionSender(
                host: host,
                port: endpointPort,
                key: key,
                queue: networkQueue,
                includePeerToPeer: linkInfo?.medium.requiresPeerToPeer ?? false
            ) { [weak self] control in
                guard let self, self.activeSessionID == sessionID else { return }
                self.flushPendingMove(sessionID: sessionID)
                _ = self.sendRaw(control, sessionID: sessionID)
            }
        case let .pong(id):
            guard probeID == id else { return }
            cancelProbe()
            resumeLiveViewIfReady()
        case let .helloAck(accepted, status, hostName, _, reason, serverEphemeralKey, challenge, hostID):
            let displayHost = connectingHostName ?? hostName
            switch status {
            case .challengeRequired:
                guard let handshake = pendingHandshake,
                      let serverEphemeralKey,
                      let challenge,
                      let channel = try? handshake.deriveChannel(
                        peerEphemeralPublicKey: serverEphemeralKey,
                        challenge: challenge,
                        isServer: false
                      ),
                      let signature = try? identity.sign(
                        ControlHandshake.authTranscript(
                            clientID: clientID,
                            clientEphemeralPublicKey: handshake.publicKey,
                            serverEphemeralPublicKey: serverEphemeralKey,
                            challenge: challenge
                        )
                      ) else {
                    terminateConnection(
                        reason: .rejectedOrIncompatible(message: "安全通道握手失败"),
                        expectedSessionID: sessionID
                    )
                    return
                }
                pendingHandshake = nil
                controlChannel = channel
                isControlChannelEncrypted = true
                _ = sendRaw(.authProof(signature: signature), sessionID: sessionID)
            case .authorized where accepted:
                pendingHandshake = nil
                if let known = savedHosts.first(where: { $0.name == displayHost })?.installationID,
                   known != hostID {
                    terminateConnection(reason: .rejectedOrIncompatible(message: "同名 Mac 的设备标识已变化，请核对后移除旧记录再连接。"),
                                        expectedSessionID: sessionID)
                    return
                }
                if wakeAttempt != nil {
                    cancelWake()
                    wakeDisplaySession = sessionID
                }
                rememberHost(displayHost, installationID: hostID)
                lastAutoReconnectAttempt = nil
                connectionIssue = nil
                connectionState = .connected(hostName: displayHost)
                updateBrowsingPolicyForConnection()
            case .pendingApproval:
                pendingHandshake = nil
                cancelWake()
                connectionState = .awaitingApproval(hostName: displayHost, deviceCode: deviceShortCode)
            case .rejected, .protocolMismatch, .authorized:
                terminateConnection(
                    reason: .rejectedOrIncompatible(message: reason ?? "连接被 Mac 拒绝"),
                    expectedSessionID: sessionID
                )
            }
        case let .hostState(_, appName, bundleIdentifier, icon, extendedKeys, mediaKeys, imagePaste, screenCapture, liveView, bracketKeys, composerFocus, voiceInputActive, appSwitcher, codexThreads, phoneMicrophone, codexSelection, focusNavigation, filePaste, codexArchive, smartAction, dialogPrompts, bluetoothReminders, wakeDisplay, sleepControl, voiceInput):
            supportsPhoneMicrophone = phoneMicrophone == true
            supportsFilePaste = filePaste == true
            supportsImagePaste = imagePaste == true
            supportsExtendedKeys = extendedKeys == true
            supportsMediaKeys = mediaKeys == true
            supportsScreenCapture = screenCapture == true
            self.voiceInputActive = voiceInputActive == true
            self.voiceInput = voiceInput.map {
                PadVoiceInput(name: $0.name, shortcut: $0.shortcut,
                              iconPNG: $0.iconPNG.flatMap { $0.count <= 16_384 ? $0 : nil })
            }
            supportsComposerFocus = composerFocus == true
            supportsBracketKeys = bracketKeys == true
            supportsLiveView = liveView == true
            supportsAppSwitcher = appSwitcher == true
            supportsFocusNavigation = focusNavigation == true
            if !supportsFocusNavigation {
                focusNavState = .inactive
            }
            supportsSleepControl = sleepControl == true
            supportsWakeDisplay = wakeDisplay == true
            if wakeDisplaySession == sessionID, isConnected {
                wakeDisplaySession = nil
                if supportsWakeDisplay { send(.wakeDisplay) }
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
            if PadActionVisuals.isWindowsBundleID(bundleIdentifier),
               case let .connected(name) = connectionState,
               let idx = savedHosts.firstIndex(where: { $0.name == name }),
               !savedHosts[idx].isWindows {
                let existing = savedHosts[idx]
                savedHosts[idx] = PadSavedHost(
                    id: existing.id,
                    name: existing.name,
                    installationID: existing.installationID,
                    directHost: existing.directHost,
                    directPort: existing.directPort,
                    platform: "windows"
                )
                PadSavedHost.save(savedHosts, to: defaults)
            }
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
            loadNavigationPage(session: sessionID)
        case let .codexArchived(id, message):
            codexBrowser.archived(id, error: message)
        case let .codexOpened(id, message):
            codexBrowser.opened(id, error: message)
            if message == nil { loadCurrentProject(session: sessionID) }
        case let .runningAppsResponse(requestID, apps):
            handleRunningAppsResponse(requestID: requestID, apps: apps)
        case let .liveViewTargetsResponse(requestID, targets):
            handleLiveViewTargetsResponse(requestID: requestID, targets: targets)
        case let .liveViewOffer(requestID, streamID, port, key, metadata):
            handleLiveViewOffer(requestID: requestID, streamID: streamID, port: port, key: key, metadata: metadata, sessionID: sessionID)
        case let .liveViewState(metadata):
            handleLiveViewState(metadata: metadata)
        case let .liveViewError(requestID, streamID, reason, message):
            handleLiveViewError(requestID: requestID, streamID: streamID, reason: reason, message: message)
        case let .screenCaptureFrame(requestID, captureID, displayID, displays, pixelWidth, pixelHeight, windows, previewJPEG):
            handleScreenCaptureFrame(
                requestID: requestID,
                captureID: captureID,
                displayID: displayID,
                displays: displays,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                windows: windows,
                previewJPEG: previewJPEG,
                sessionID: sessionID
            )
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

    private func rememberHost(_ name: String, installationID: UUID?) {
        standaloneWakeNotice = nil
        savedHosts = PadSavedHost.authorized(
            name,
            installationID: installationID,
            in: savedHosts,
            directHost: connectingDirectEndpoint?.host,
            directPort: connectingDirectEndpoint?.port,
            platform: connectingHostPlatform
        )
        PadSavedHost.save(savedHosts, to: defaults)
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

    func cancelScheduledReconnect() {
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
            finishDiscoveryRefresh()
            scheduleBrowserRetryIfNeeded()
        } else {
            consecutiveTransientDiscoveryFailures = 0
            discoveryIssue = issue
            discoveryError = issue.technicalDetail
            finishDiscoveryRefresh()
            scheduleBrowserRetryIfNeeded()
        }
    }

    private func scheduleBrowserRetryIfNeeded(delay: TimeInterval? = nil) {
        guard isBrowsingDesired, !isBrowsingPausedForLink, browser == nil, browserRetryTask == nil else { return }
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
        guard wakeAttempt == nil, autoReconnectEnabled, !userDisconnected, !suppressAutoReconnect, canAutoReconnect,
              let targetHostName else {
            cancelScheduledReconnect()
            return
        }
        let discoveredMatch = discoveredHosts.first(where: { $0.name == targetHostName })
        let directSaved = savedHosts.first(where: { $0.name == targetHostName && $0.isDirect })
        guard discoveredMatch != nil || directSaved != nil else {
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
        if let discoveredMatch {
            beginConnection(to: discoveredMatch, directEndpoint: nil)
        } else if let directSaved,
                  let directHost = directSaved.directHost,
                  let directPort = directSaved.directPort,
                  let nwPort = NWEndpoint.Port(rawValue: directPort) {
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(directHost), port: nwPort)
            beginConnection(
                to: PadDiscoveredHost(name: directSaved.name, endpoint: endpoint),
                directEndpoint: (host: directHost, port: directPort)
            )
        }
    }
}
