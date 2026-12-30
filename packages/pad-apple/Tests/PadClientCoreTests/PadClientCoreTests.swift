import Foundation
import Network
import Testing
@testable import PadClientCore
@testable import PadProtocol

private final class FakeClientTransport: PadClientTransport, @unchecked Sendable {
    var remoteHost: NWEndpoint.Host? = .ipv4(.loopback)
    var linkInfo: PadLinkInfo?
    private let autoReady: Bool
    private let lock = NSLock()
    private var receiveHandler: (@Sendable (Data?, Bool, String?) -> Void)?
    private var pathUpdateHandler: (@Sendable (PadLinkInfo?) -> Void)?
    private var pendingEvents: [(Data?, Bool, String?)] = []
    private var _sentCommands: [PadCommand] = []
    private var heldMoves: [@Sendable (String?) -> Void] = []
    private var holdMoves = false

    init(autoReady: Bool = true, linkInfo: PadLinkInfo? = nil) {
        self.autoReady = autoReady
        self.linkInfo = linkInfo
    }

    func setPathUpdateHandler(_ handler: (@Sendable (PadLinkInfo?) -> Void)?) {
        lock.withLock { pathUpdateHandler = handler }
    }

    func emitPath(_ info: PadLinkInfo?) {
        let handler = lock.withLock {
            linkInfo = info
            return pathUpdateHandler
        }
        handler?(info)
    }

    func pauseMoves() { lock.withLock { holdMoves = true } }

    func finishMove() {
        let completion = lock.withLock { heldMoves.isEmpty ? nil : heldMoves.removeFirst() }
        completion?(nil)
    }

    private var _cancelled = false
    private var _onStateChange: (@Sendable (PadClientTransportState) -> Void)?

    var sentCommands: [PadCommand] {
        lock.withLock { _sentCommands }
    }

    var isCancelled: Bool {
        lock.withLock { _cancelled }
    }

    var hasReceiveHandler: Bool {
        lock.withLock { receiveHandler != nil }
    }

    func start(
        queue: DispatchQueue,
        onStateChange: @escaping @Sendable (PadClientTransportState) -> Void
    ) {
        lock.withLock { _onStateChange = onStateChange }
        if autoReady {
            onStateChange(.ready)
        }
    }

    func send(data: Data, completion: @escaping @Sendable (String?) -> Void) {
        var buffer = PadFrameBuffer()
        if let commands = try? buffer.append(data) {
            let held = lock.withLock {
                _sentCommands.append(contentsOf: commands)
                if holdMoves, case .pointerDelta = commands.first {
                    heldMoves.append(completion)
                    return true
                }
                return false
            }
            if held { return }
        }
        completion(nil)
    }

    func receive(handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
        let nextEvent: (Data?, Bool, String?)? = lock.withLock {
            if !pendingEvents.isEmpty {
                return pendingEvents.removeFirst()
            }
            receiveHandler = handler
            return nil
        }
        if let nextEvent {
            handler(nextEvent.0, nextEvent.1, nextEvent.2)
        }
    }

    func cancel() {
        lock.withLock {
            _cancelled = true
            receiveHandler = nil
            pendingEvents.removeAll()
            _onStateChange = nil
        }
    }

    private func enqueueIncoming(_ event: (Data?, Bool, String?)) {
        let handler: (@Sendable (Data?, Bool, String?) -> Void)? = lock.withLock {
            if let current = receiveHandler {
                receiveHandler = nil
                return current
            }
            pendingEvents.append(event)
            return nil
        }
        handler?(event.0, event.1, event.2)
    }

    func emitIncoming(_ command: PadCommand) throws {
        let data = try PadFrameCodec.encode(command)
        enqueueIncoming((data, false, nil))
    }

    func emitRaw(_ data: Data) {
        enqueueIncoming((data, false, nil))
    }

    func emitEOF() {
        enqueueIncoming((nil, true, nil))
    }

    func emitReceiveError(_ message: String) {
        enqueueIncoming((nil, false, message))
    }

    func emitState(_ state: PadClientTransportState) {
        let callback = lock.withLock { _onStateChange }
        callback?(state)
    }
}

private final class FakeDiscoveryBrowser: PadDiscoveryBrowser, @unchecked Sendable {
    private let lock = NSLock()
    private let autoReady: Bool
    private var _cancelled = false
    private var _onResultsChange: (@Sendable ([PadDiscoveredHost]) -> Void)?
    private var _onStateChange: (@Sendable (PadDiscoveryState) -> Void)?

    init(autoReady: Bool = true) {
        self.autoReady = autoReady
    }

    var isCancelled: Bool {
        lock.withLock { _cancelled }
    }

    var savedResultsCallback: (@Sendable ([PadDiscoveredHost]) -> Void)? {
        lock.withLock { _onResultsChange }
    }

    func start(
        queue: DispatchQueue,
        onResultsChange: @escaping @Sendable ([PadDiscoveredHost]) -> Void,
        onStateChange: @escaping @Sendable (PadDiscoveryState) -> Void
    ) {
        lock.withLock {
            _onResultsChange = onResultsChange
            _onStateChange = onStateChange
        }
        if autoReady {
            onStateChange(.ready)
        }
    }

    func cancel() {
        lock.withLock { _cancelled = true }
    }

    func emitHosts(_ hosts: [PadDiscoveredHost]) {
        let callback = lock.withLock { _onResultsChange }
        callback?(hosts)
    }

    func emitState(_ state: PadDiscoveryState) {
        let callback = lock.withLock { _onStateChange }
        callback?(state)
    }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func get() -> T {
        lock.withLock { value }
    }

    func update(_ transform: (inout T) -> Void) {
        lock.withLock { transform(&value) }
    }
}

private func makeClientDefaults() -> (UserDefaults, String) {
    let suite = "fun.yunle.pad.client.tests.\(UUID().uuidString)"
    let defaults = makeInMemoryTestDefaults(suite: suite)
    cleanupTestDefaults(defaults, suite: suite)
    return (defaults, suite)
}

private func makeHost(_ name: String = "StudioMac") -> PadDiscoveredHost {
    PadDiscoveredHost(name: name, endpoint: .service(name: name, type: PadServiceConstants.bonjourTCPType, domain: "local", interface: nil))
}

@MainActor
private func requireEventually(
    _ condition: @MainActor () -> Bool,
    timeoutMs: Int = 1_000,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1_000)
    while !condition(), Date() < deadline {
        try? await Task.sleep(for: .milliseconds(2))
    }
    try #require(condition(), sourceLocation: sourceLocation)
}

@Suite("PadClientCore")
struct PadClientCoreTests {
    @Test("Wake reconnects only the remembered service and waits for authorization and host capability")
    @MainActor
    func networkWakeReconnect() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("StudioMac", forKey: PadLANClient.lastHostNameKey)
        let transports = Box<[FakeClientTransport]>([])
        let client = PadLANClient(
            clientName: "Test", defaults: defaults,
            transportFactory: { host in
                #expect(host.name == "StudioMac")
                let transport = FakeClientTransport()
                transports.update { $0.append(transport) }
                return transport
            },
            browserFactory: { FakeDiscoveryBrowser() }
        )
        client.autoReconnectEnabled = false
        client.networkWake = { name in
            #expect(name == "StudioMac")
            if transports.get().count > 1 { try await Task.sleep(for: .seconds(5)) }
        }
        client.wakeMac()
        client.wakeMac()
        try await requireEventually { client.wakeAttempt == 2 }
        let transport = try #require(transports.get().last)
        #expect(transports.get().first?.isCancelled == true)
        try transport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "StudioMac",
                                              protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
        try await requireEventually { client.isConnected }
        #expect(client.wakeAttempt == nil)
        #expect(!transport.sentCommands.contains(.wakeDisplay))
        let state = PadCommand.hostState(hostName: "StudioMac", appName: "Finder", bundleIdentifier: nil, wakeDisplay: true)
        try transport.emitIncoming(state)
        try transport.emitIncoming(state)
        try await requireEventually { transport.sentCommands.contains(.wakeDisplay) }
        #expect(transport.sentCommands.filter { $0 == .wakeDisplay }.count == 1)
        client.disconnect()
    }

    @Test("Wake stops after three attempts and respects cancellation and forgetting")
    @MainActor
    func networkWakeTimeout() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("StudioMac", forKey: PadLANClient.lastHostNameKey)
        let client = PadLANClient(clientName: "Test", defaults: defaults,
                                  transportFactory: { _ in FakeClientTransport() },
                                  browserFactory: { FakeDiscoveryBrowser() })
        var attempts = 0
        client.networkWake = { _ in attempts += 1 }
        client.wakeMac()
        try await requireEventually { client.wakeError != nil }
        #expect(attempts == 3)
        #expect(client.activeSessionID == nil)
        client.networkWake = { _ in try await Task.sleep(for: .seconds(5)) }
        client.wakeMac()
        try await requireEventually { client.activeSessionID != nil }
        client.disconnect()
        #expect(client.wakeAttempt == nil)
        #expect(client.wakeError == nil)
        client.clearRememberedHost()
        #expect(!client.canWakeMac)
    }

    @Test("Foreground probes ignore stale replies and restore live view only after a healthy session")
    @MainActor
    func foregroundRecovery() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let transports = Box<[FakeClientTransport]>([])
        let browser = FakeDiscoveryBrowser()
        let client = PadLANClient(
            clientName: "Test", defaults: defaults,
            transportFactory: { _ in
                let transport = FakeClientTransport()
                transports.update { $0.append(transport) }
                return transport
            },
            browserFactory: { browser }
        )
        let host = makeHost()
        let ack = PadCommand.helloAck(accepted: true, status: .authorized, hostName: host.name,
                                       protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        let state = PadCommand.hostState(hostName: host.name, appName: "Finder", bundleIdentifier: nil, liveView: true)
        let config = PadLiveViewConfig(target: .application(bundleID: "com.apple.finder"), quality: .sharp)
        func starts(_ transport: FakeClientTransport) -> [PadLiveViewConfig] {
            transport.sentCommands.compactMap {
                guard case let .liveViewStart(_, config, _) = $0 else { return nil }
                return config
            }
        }

        client.startBrowsing()
        browser.emitHosts([host])
        try await requireEventually { !client.discoveredHosts.isEmpty }
        client.connect(to: host)
        let first = try #require(transports.get().first)
        try first.emitIncoming(ack)
        try first.emitIncoming(state)
        try await requireEventually { client.supportsLiveView }
        client.startLiveView(config: config)
        client.handleScenePhaseInactive()
        client.handleScenePhaseActive()
        guard case let .ping(old) = first.sentCommands.last else { Issue.record("Missing ping"); return }
        client.handleScenePhaseInactive()
        client.handleScenePhaseActive()
        guard case let .ping(current) = first.sentCommands.last else { Issue.record("Missing second ping"); return }
        #expect(old != current)
        try first.emitIncoming(.pong(id: old))
        try first.emitIncoming(.hostState(hostName: host.name, appName: "Mail", bundleIdentifier: nil, liveView: true))
        try await requireEventually { client.hostFrontmostApp == "Mail" }
        #expect(starts(first).count == 1)
        try first.emitIncoming(.pong(id: current))
        try await requireEventually { starts(first).count == 2 }

        client.handleScenePhaseInactive()
        client.handleScenePhaseActive()
        try await requireEventually({ transports.get().count == 2 }, timeoutMs: 3000)
        #expect(first.isCancelled)
        let second = transports.get()[1]
        try second.emitIncoming(ack)
        try await requireEventually { client.isConnected }
        #expect(starts(second).isEmpty)
        try second.emitIncoming(state)
        try await requireEventually { starts(second) == [config.sanitized()] }

        client.handleScenePhaseInactive()
        client.stopLiveView()
        client.handleScenePhaseActive()
        guard case let .ping(last) = second.sentCommands.last else { Issue.record("Missing final ping"); return }
        try second.emitIncoming(.pong(id: last))
        try second.emitIncoming(.hostState(hostName: host.name, appName: "Mail", bundleIdentifier: nil, liveView: true))
        try await requireEventually { client.hostFrontmostApp == "Mail" }
        #expect(starts(second).count == 1)
    }

    @Test("Reconnects after clean EOF, receive error, and decode error")
    @MainActor
    func reconnectsOnTransportLoss() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])
        let clock = Box<Date>(Date(timeIntervalSince1970: 1_000))

        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 1.0,
            browserRetryInterval: 60.0,
            pasteAckTimeout: .seconds(5),
            now: { clock.get() }
        )

        let host = makeHost()
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }

        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        // 1. Clean EOF triggers automatic reconnect.
        clock.update { $0 = $0.addingTimeInterval(5) }
        transports.get()[0].emitEOF()
        try await requireEventually { transports.get().count == 2 }
        try transports.get()[1].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        // 2. Receive error triggers automatic reconnect.
        clock.update { $0 = $0.addingTimeInterval(5) }
        transports.get()[1].emitReceiveError("reset by peer")
        try await requireEventually { transports.get().count == 3 }
        try transports.get()[2].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        // 3. Invalid oversized frame triggers automatic reconnect.
        clock.update { $0 = $0.addingTimeInterval(5) }
        var hugeLen = UInt32(PadServiceConstants.maxFrameSize + 10).bigEndian
        var badFrame = Data()
        withUnsafeBytes(of: &hugeLen) { badFrame.append(contentsOf: $0) }
        transports.get()[2].emitRaw(badFrame)
        try await requireEventually { transports.get().count == 4 }
    }

    @Test("Releases obsolete transport without retain cycle even after active receive loop starts")
    @MainActor
    func transportDeallocatesOnDisconnect() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        final class WeakTransportBox: @unchecked Sendable {
            private let lock = NSLock()
            private weak var _value: FakeClientTransport?
            var value: FakeClientTransport? {
                get { lock.withLock { _value } }
                set { lock.withLock { _value = newValue } }
            }
        }
        let weakTransport = WeakTransportBox()
        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                weakTransport.value = t
                return t
            },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0
        )

        client.connect(to: makeHost())
        try await requireEventually { weakTransport.value?.hasReceiveHandler == true }
        client.disconnect()
        try await requireEventually { weakTransport.value == nil }
    }

    @Test("Preserves manual disconnect across foreground activation")
    @MainActor
    func manualDisconnectRespectedOnForeground() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])

        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 0.1,
            browserRetryInterval: 60.0
        )

        let host = makeHost()
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }

        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        client.disconnect()
        #expect(client.connectionState == .disconnected)
        client.handleScenePhaseActive()
        try await Task.sleep(for: .milliseconds(30))
        #expect(client.connectionState == .disconnected)
        #expect(transports.get().count == 1)
    }

    @Test("Browser failure clears stale results, ignores saved late callback, and recovers on cancellation")
    @MainActor
    func browserFailureIsolationAndRecovery() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])

        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 0.1,
            browserRetryInterval: 0.03
        )

        let host = makeHost("MacA")
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        let oldBrowser = browsers.get()[0]
        let savedOldResultsCallback = try #require(oldBrowser.savedResultsCallback)
        oldBrowser.emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }

        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        // Browser failure clears stale hosts without disturbing the active connection.
        oldBrowser.emitState(.failed("PolicyDenied"))
        try await requireEventually { client.discoveryError == "PolicyDenied" && client.discoveredHosts.isEmpty }
        #expect(client.isConnected)

        // Wait for automatic retry to create a fresh browser and publish fresh results.
        try await requireEventually { browsers.get().count >= 2 && client.discoveryError == nil }
        let replacementBrowser = browsers.get()[1]
        let freshHost = makeHost("MacFresh")
        replacementBrowser.emitHosts([freshHost])
        try await requireEventually { client.discoveredHosts == [freshHost] }

        // Invoking the SAVED callback captured from the replaced browser must NOT overwrite fresh results.
        savedOldResultsCallback([makeHost("StaleMac")])
        try await Task.sleep(for: .milliseconds(20))
        #expect(client.discoveredHosts == [freshHost])

        // Unexpected browser cancellation also clears stale results and schedules recovery.
        let countBeforeCancel = browsers.get().count
        browsers.get()[countBeforeCancel - 1].emitState(.cancelled)
        try await requireEventually { browsers.get().count > countBeforeCancel && client.discoveredHosts.isEmpty }
    }

    @Test("Explicit host switch failing before authorization retries the intended host, not the previous host")
    @MainActor
    func hostSwitchPreservesReconnectIntent() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let connectedNames = Box<[String]>([])
        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])
        let clock = Box<Date>(Date(timeIntervalSince1970: 2_000))

        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { host in
                let t = FakeClientTransport()
                connectedNames.update { $0.append(host.name) }
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 1.0,
            browserRetryInterval: 60.0,
            now: { clock.get() }
        )

        let macA = makeHost("MacA")
        let macB = makeHost("MacB")
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([macA, macB])
        try await requireEventually { client.discoveredHosts.count == 2 }

        // Authorize on MacA so it becomes lastConnectedHostName.
        client.connect(to: macA)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: macA.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected && client.lastConnectedHostName == "MacA" }

        // Explicitly switch to MacB, then drop transport before MacB authorizes.
        clock.update { $0 = $0.addingTimeInterval(5) }
        client.connect(to: macB)
        try await requireEventually { transports.get().count == 2 }
        transports.get()[1].emitState(.failed("network down"))
        try await requireEventually { transports.get().count == 3 }
        #expect(connectedNames.get() == ["MacA", "MacB", "MacB"])
    }

    @Test("Handles pending approval then authorization, and suppresses auto-reconnect on rejection")
    @MainActor
    func pairingStates() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])

        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 0.1,
            browserRetryInterval: 60.0
        )

        let host = makeHost()
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }

        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: false, status: .pendingApproval, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: "等待批准")
        )
        try await requireEventually {
            client.connectionState == .awaitingApproval(hostName: host.name, deviceCode: client.deviceShortCode)
        }
        #expect(!client.isConnected)

        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }
        #expect(client.lastConnectedHostName == host.name)

        // Rejection must fail cleanly and NOT spin-loop reconnect.
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: false, status: .rejected, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: "已拒绝")
        )
        try await requireEventually { client.connectionState == .failed(message: "已拒绝") }
        try await Task.sleep(for: .milliseconds(30))
        #expect(client.connectionState == .failed(message: "已拒绝"))
        #expect(transports.get().count == 1)
    }

    @Test("Clipboard submissions never replace or clear an existing draft")
    @MainActor
    func clipboardSubmission() throws {
        let controller = PadDraftSubmissionController(initialDraft: "unsent")
        let session = UUID()
        #expect(controller.beginSubmission(sessionID: session, clipboardText: "  ") == nil)
        let text = "  clipboard\n"
        let request = try #require(controller.beginSubmission(sessionID: session, clipboardText: text))
        #expect(request.text == text)
        #expect(controller.beginSubmission(sessionID: session) == nil)
        #expect(controller.completeSubmission(requestID: request.requestID, sessionID: session, ok: true, message: nil))
        #expect(controller.draftText == "unsent")
        let next = try #require(controller.beginSubmission(sessionID: session, clipboardText: text))
        controller.draftText = "edited"
        #expect(controller.completeSubmission(requestID: next.requestID, sessionID: session, ok: false, message: "failed"))
        #expect(controller.draftText == "edited")
        #expect(controller.errorMessage == "failed")
    }

    @Test("Preserves meaningful whitespace, handles live transport ACK, and ignores late ACKs")
    @MainActor
    func draftPreservationAndTransportAck() async throws {
        let rawDraft = "    let x = 1\n  return x  "
        let controller = PadDraftSubmissionController(initialDraft: rawDraft)
        let sessionA = UUID()
        let sessionB = UUID()

        // 1. Payload preserves indentation, trailing spaces, and newlines verbatim.
        let req1 = try #require(controller.beginSubmission(sessionID: sessionA, requestID: "req-1"))
        #expect(req1.text == rawDraft)
        controller.draftText = rawDraft + " "
        #expect(controller.completeSubmission(requestID: req1.requestID, sessionID: sessionA, ok: true, message: nil))
        #expect(controller.draftText == rawDraft + " ")
        #expect(!controller.isSending)

        // 2. Host rejection keeps draft and surfaces error.
        let req2 = try #require(controller.beginSubmission(sessionID: sessionA, requestID: "req-2"))
        #expect(controller.completeSubmission(requestID: req2.requestID, sessionID: sessionA, ok: false, message: "Mac 拒绝"))
        #expect(controller.draftText == rawDraft + " ")
        #expect(controller.errorMessage == "Mac 拒绝")

        // 3. Stale completion from previous session is ignored after host switch.
        let req3 = try #require(controller.beginSubmission(sessionID: sessionA, requestID: "req-3"))
        controller.cancelIfSessionChanged(activeSessionID: sessionB)
        #expect(!controller.completeSubmission(requestID: req3.requestID, sessionID: sessionA, ok: true, message: nil))
        #expect(controller.draftText == rawDraft + " ")

        // 4. Live transport pasteResult(ok: true) clears unchanged draft and ignores late duplicate ACK.
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let transports = Box<[FakeClientTransport]>([])
        let client = PadLANClient(
            clientName: "LivePhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0,
            pasteAckTimeout: .milliseconds(45)
        )
        let host = makeHost()
        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }
        let activeSession = try #require(client.activeSessionID)

        let liveReq = try #require(controller.beginSubmission(sessionID: activeSession, requestID: "req-live"))
        var callbacks = 0
        client.sendPasteText(requestID: liveReq.requestID, sessionID: activeSession, text: liveReq.text, pressReturnAfter: false) { ok, msg in
            callbacks += 1
            controller.completeSubmission(requestID: liveReq.requestID, sessionID: activeSession, ok: ok, message: msg)
        }
        try transports.get()[0].emitIncoming(.pasteResult(requestID: "req-live", ok: true, message: "恢复原剪贴板失败"))
        try await requireEventually { controller.draftText == "" && callbacks == 1 }
        #expect(controller.warningMessage == "恢复原剪贴板失败")

        // 5. Client timeout fails unanswered request cleanly and ignores late ACK afterward.
        controller.draftText = "keep-on-timeout"
        let timeoutReq = try #require(controller.beginSubmission(sessionID: activeSession, requestID: "req-timeout"))
        var timeoutOutcome: (Bool, String?)?
        var timeoutCallbacks = 0
        client.sendPasteText(requestID: timeoutReq.requestID, sessionID: activeSession, text: timeoutReq.text, pressReturnAfter: false) { ok, msg in
            timeoutCallbacks += 1
            timeoutOutcome = (ok, msg)
            controller.completeSubmission(requestID: timeoutReq.requestID, sessionID: activeSession, ok: ok, message: msg)
        }
        try await requireEventually { timeoutCallbacks == 1 }
        #expect(timeoutOutcome?.0 == false)
        #expect(timeoutOutcome?.1?.contains("超时") == true)
        #expect(controller.draftText == "keep-on-timeout")

        try transports.get()[0].emitIncoming(.pasteResult(requestID: "req-timeout", ok: true, message: nil))
        try await Task.sleep(for: .milliseconds(25))
        #expect(timeoutCallbacks == 1)
        #expect(controller.draftText == "keep-on-timeout")
    }

    @Test("Repeatable button cancels on disconnect/reconnect and stays disarmed after scene cancellation until release")
    @MainActor
    func repeatablePressLifecycle() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let browsers = Box<[FakeDiscoveryBrowser]>([])
        let clock = Box<Date>(Date(timeIntervalSince1970: 3_000))
        let client = PadLANClient(
            clientName: "RepeatPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: {
                let b = FakeDiscoveryBrowser()
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 0.5,
            browserRetryInterval: 60.0,
            now: { clock.get() }
        )

        let host = makeHost()
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }
        client.connect(to: host)
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }
        let firstSession = try #require(client.activeSessionID)

        var firedSessions: [UUID?] = []
        let controller = PadRepeatablePressController(
            initialDelay: .milliseconds(25),
            repeatInterval: .milliseconds(20)
        )

        // Start repeating on session 1, then drop & reconnect to session 2.
        controller.pressBegan(sessionID: firstSession, inBounds: true) { firedSessions.append($0) }
        try await requireEventually { firedSessions.count >= 2 }
        let countBeforeDrop = firedSessions.count

        clock.update { $0 = $0.addingTimeInterval(5) }
        transports.get()[0].emitEOF()
        try await requireEventually { transports.get().count == 2 }
        controller.cancelIfSessionChanged(activeSessionID: client.activeSessionID)
        try transports.get()[1].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected && client.activeSessionID != firstSession }
        try await Task.sleep(for: .milliseconds(60))
        #expect(firedSessions.count == countBeforeDrop)
        #expect(firedSessions.allSatisfy { $0 == firstSession })

        // Scene interruption cancels and refuses to fire on subsequent drag-release until a brand new press.
        controller.pressBegan(sessionID: client.activeSessionID, inBounds: true) { firedSessions.append($0) }
        controller.cancel()
        controller.dragChanged(inBounds: true)
        controller.pressEnded(inBounds: true) { firedSessions.append($0) }
        try await Task.sleep(for: .milliseconds(45))
        #expect(firedSessions.count == countBeforeDrop)
    }
}

struct PadAirMouseMapperTests {
    private let mapper = PadAirMouseMapper(sensitivity: 100)
    private let upright = SIMD3<Double>(0, -1, 0)

    @Test(arguments: [
        SIMD3<Double>(0, -1, 0),
        SIMD3<Double>(0, 0, -1),
        SIMD3<Double>(0, -0.6, -0.8),
        SIMD3<Double>(1, 0, 0),
        SIMD3<Double>(-1, 0, 0),
        SIMD3<Double>(0.6, -0.8, 0),
    ])
    func yawFollowsGravityAcrossAllOrientations(gravity: SIMD3<Double>) throws {
        let right = try #require(mapper.delta(rotationRate: gravity, gravity: gravity, dt: 0.1))
        let left = try #require(mapper.delta(rotationRate: -gravity, gravity: gravity, dt: 0.1))
        #expect(abs(right.dx - 14.5) < 1e-9)
        #expect(abs(left.dx + right.dx) < 1e-9)
        #expect(abs(right.dy) < 1e-9 && abs(left.dy) < 1e-9)
    }

    @Test func pitchUsesScreenCoordinatesInPortraitAndLandscape() throws {
        let up = try #require(mapper.delta(rotationRate: .init(1, 0, 0), gravity: upright, dt: 0.1))
        let down = try #require(mapper.delta(rotationRate: .init(-1, 0, 0), gravity: upright, dt: 0.1))
        #expect(up.dy < 0 && down.dy == -up.dy)
        #expect(abs(up.dx) < 1e-9 && abs(down.dx) < 1e-9)

        let landscapeRight = SIMD3<Double>(1, 0, 0)
        let lsUp = try #require(mapper.delta(rotationRate: .init(0, 1, 0), gravity: landscapeRight, dt: 0.1))
        #expect(lsUp.dy < 0 && abs(lsUp.dx) < 1e-9)
    }

    @Test func airMouseRampsSmoothlyOutOfRest() throws {
        let slow = try #require(mapper.delta(rotationRate: upright * 0.061, gravity: upright, dt: 1 / 60))
        let steady = try #require(mapper.delta(rotationRate: upright * 0.2, gravity: upright, dt: 1 / 60))
        #expect(slow.dx > 0 && slow.dx < 0.001)
        #expect(abs(steady.dx - 100 * 0.2 * 1.09 / 60) < 1e-9)
        let precise = PadAirMouseMapper(sensitivity: 50)
        let half = try #require(precise.delta(rotationRate: upright * 0.2, gravity: upright, dt: 1 / 60))
        #expect(half.dx == steady.dx / 2)
    }

    @Test func filtersJitterBoundsIntervalAndChecksBoundaries() throws {
        #expect(mapper.delta(rotationRate: .init(0.03, 0.04, 1), gravity: upright, dt: 0.01) == nil)
        #expect(mapper.delta(rotationRate: .init(0.06, 0, 0), gravity: upright, dt: 0.01) == nil)
        #expect(mapper.delta(rotationRate: .init(0.061, 0, 0), gravity: upright, dt: 0.01) != nil)
        #expect(mapper.delta(rotationRate: upright, gravity: upright, dt: -1) == nil)
        #expect(mapper.delta(rotationRate: upright, gravity: upright, dt: 0) == nil)
        #expect(mapper.delta(rotationRate: .init(.nan, 0, 0), gravity: upright, dt: 0.01) == nil)
        #expect(mapper.delta(rotationRate: upright, gravity: .init(0, .infinity, 0), dt: 0.01) == nil)
        #expect(mapper.delta(rotationRate: upright, gravity: upright, dt: .nan) == nil)

        // Exact dt == 0.1 matches clamped dt == 1.0 for identical rotation rate.
        let atLimit = try #require(mapper.delta(rotationRate: upright * 10, gravity: upright, dt: 0.1))
        let stalled = try #require(mapper.delta(rotationRate: upright * 10, gravity: upright, dt: 1))
        #expect(abs(stalled.dx - 280) < 1e-9)
        #expect(abs(atLimit.dx - stalled.dx) < 1e-9)

        // Identical steady motion integrated at 60Hz and 120Hz yields equivalent displacement.
        let rate = SIMD3<Double>(0, -0.5, 0)
        var total60 = 0.0
        for _ in 0..<60 {
            total60 += try #require(mapper.delta(rotationRate: rate, gravity: upright, dt: 1.0 / 60.0)).dx
        }
        var total120 = 0.0
        for _ in 0..<120 {
            total120 += try #require(mapper.delta(rotationRate: rate, gravity: upright, dt: 1.0 / 120.0)).dx
        }
        #expect(abs(total60 - total120) < 1e-9)
    }
}

@Suite("PadTouchpadAndApproval")
struct PadTouchpadAndApprovalTests {
    @Test("Both scroll strips preserve the pointer area and exclude the split resize handle")
    func scrollStripBounds() {
        for (width, inset, size) in [(390, 0, 48), (420, 32, 48), (232, 32, 30), (0, 32, 0)] {
            let end = CGFloat(max(0, width - inset))
            let left = PadTouchpadKinematics.scrollStrip(width: CGFloat(width), trailingInset: CGFloat(inset), edge: .left)
            let right = PadTouchpadKinematics.scrollStrip(width: CGFloat(width), trailingInset: CGFloat(inset), edge: .right)
            #expect(left == 0..<CGFloat(size))
            #expect(right == (end - CGFloat(size))..<end)
            #expect(!left.contains(CGFloat(size)))
            #expect(!right.contains(end))
            #expect(!left.overlaps(right))
            #expect(right.lowerBound - left.upperBound >= end * 0.7)
        }
    }

    @Test("Pointer kinematics provide sub-pixel precision when slow and ramp cleanly for TV sweeps")
    func pointerKinematics() throws {
        #expect(PadTouchpadKinematics.pointerDelta(rawDX: 0.01, rawDY: 0.01, dt: 1.0 / 120.0) == nil)
        #expect(PadTouchpadKinematics.pointerDelta(rawDX: 2, rawDY: 0, dt: 0) == nil)

        let slow = try #require(PadTouchpadKinematics.pointerDelta(rawDX: 0.5, rawDY: 0, dt: 1.0 / 60.0))
        let fast = try #require(PadTouchpadKinematics.pointerDelta(rawDX: 12, rawDY: 0, dt: 1.0 / 120.0))
        let slowGain = slow.dx / 0.5
        let fastGain = fast.dx / 12.0
        #expect(abs(slowGain - 1.45) < 1e-6)
        #expect(fastGain > slowGain * 2.0)
    }

    @Test("Caret scrubber locks horizontal axis, supports selection shift, and supports word jump option")
    func caretScrubber() {
        var scrubber = PadCaretScrubber(horizontalStep: 16, verticalStep: 24, wordHorizontalStep: 26, axisLockRatio: 2.2)

        // Axis-locked horizontal scrub locks gesture-wide across subsequent diagonal drift samples.
        let rightCmds = scrubber.feed(dx: 34, dy: 5, isSelecting: false, wordJump: false)
        #expect(rightCmds == [
            .keyTap(keyCode: .rightArrow, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .rightArrow, modifiers: [], emitModifierFlagsChanged: false),
        ])
        let driftIgnored = scrubber.feed(dx: 16, dy: 30, isSelecting: false, wordJump: false)
        #expect(driftIgnored == [
            .keyTap(keyCode: .rightArrow, modifiers: [], emitModifierFlagsChanged: false),
        ])

        // Reset allows vertical selection scrub with .shift modifier and flagsChanged.
        scrubber.reset()
        let selectDown = scrubber.feed(dx: 2, dy: 26, isSelecting: true, wordJump: false)
        #expect(selectDown == [
            .keyTap(keyCode: .downArrow, modifiers: [.shift], emitModifierFlagsChanged: true),
        ])

        // Word jump uses .option (plus .shift when selecting) and suppresses vertical arrows.
        scrubber.reset()
        let wordLeft = scrubber.feed(dx: -30, dy: 40, isSelecting: true, wordJump: true)
        #expect(wordLeft == [
            .keyTap(keyCode: .leftArrow, modifiers: [.shift, .option], emitModifierFlagsChanged: true),
        ])
    }

    @Test("Client receives approval request, sends response, and dismisses stale sheet on disconnect")
    @MainActor
    func approvalRequestLifecycle() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let client = PadLANClient(
            clientName: "BioPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0
        )

        client.connect(to: makeHost("StudioMac"))
        try await requireEventually { transports.get().count == 1 }
        try transports.get()[0].emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: "StudioMac", protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        try transports.get()[0].emitIncoming(
            .approvalRequest(requestID: "req-bio-1", title: "敏感操作", detail: "确认继续", requireBiometric: true)
        )
        try await requireEventually { client.pendingApprovalRequest?.id == "req-bio-1" }

        client.respondToApproval(requestID: "req-bio-1", approved: true, authenticatedWithBiometrics: true)
        #expect(client.pendingApprovalRequest == nil)
        #expect(transports.get()[0].sentCommands.contains(
            .approvalResponse(requestID: "req-bio-1", approved: true, authenticatedWithBiometrics: true, message: nil)
        ))

        // Pending approval clears automatically on host cancellation or disconnect.
        try transports.get()[0].emitIncoming(
            .approvalRequest(requestID: "req-bio-cancel", title: "过期测试", detail: "取消测试", requireBiometric: true)
        )
        try await requireEventually { client.pendingApprovalRequest?.id == "req-bio-cancel" }
        try transports.get()[0].emitIncoming(.approvalCancelled(requestID: "req-bio-cancel", reason: "超时"))
        try await requireEventually { client.pendingApprovalRequest == nil }

        try transports.get()[0].emitIncoming(
            .approvalRequest(requestID: "req-bio-2", title: "二次确认", detail: "测试断开", requireBiometric: true)
        )
        try await requireEventually { client.pendingApprovalRequest?.id == "req-bio-2" }
        client.disconnect()
        #expect(client.pendingApprovalRequest == nil)
    }
}

@Test @MainActor
private func motionBackpressure() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(
        clientName: "Phone", defaults: defaults, transportFactory: { _ in transport },
        browserFactory: { FakeDiscoveryBrowser() },
        autoReconnectInterval: 60, browserRetryInterval: 60
    )
    client.connect(to: makeHost())
    try transport.emitIncoming(.helloAck(
        accepted: true, status: .authorized, hostName: "StudioMac",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil
    ))
    try await requireEventually { client.isConnected }
    let start = transport.sentCommands.count
    let step = PadCommand.pointerDelta(dx: 1, dy: -0.5)
    transport.pauseMoves()
    for _ in 0..<101 { #expect(client.send(step)) }
    #expect(Array(transport.sentCommands.dropFirst(start)) == [step])
    transport.finishMove()
    try await requireEventually { transport.sentCommands.count == start + 2 }
    #expect(transport.sentCommands.last == .pointerDelta(dx: 100, dy: -50))

    let reverse = PadCommand.pointerDelta(dx: -1, dy: 0)
    let click = PadCommand.mouseClick(button: .left)
    for command in [step, reverse, click] { #expect(client.send(command)) }
    #expect(Array(transport.sentCommands.suffix(3)) == [step, reverse, click])
    #expect(client.send(step))
    client.disconnect()
    for _ in 0..<3 { transport.finishMove() }
    await Task.yield()
    #expect(transport.sentCommands.count == start + 5)
}

@Test func passiveMotionTiming() throws {
    var timing = MotionTiming()
    let start = ContinuousClock.now
    timing.sent(epoch: 0, sequence: 0, at: start)
    timing.received(epoch: 0, sequence: 0, at: start)
    timing.sent(epoch: 1, sequence: 1, at: start)
    timing.discard(epoch: 1, sequence: 1)
    timing.received(epoch: 1, sequence: 1, at: start)
    #expect(timing.report() == nil)
    for i in 1...121 {
        let sequence = UInt64(i)
        timing.sent(epoch: 2, sequence: sequence, at: start)
        timing.received(epoch: 1, sequence: sequence, at: start)
        timing.received(epoch: 2, sequence: sequence, at: start + .milliseconds(i))
        timing.received(epoch: 2, sequence: sequence, at: start)
    }
    let report = try #require(timing.report())
    #expect(report.count == 120)
    #expect(report.median == 61.5)
    #expect(report.p95 == 115)
    #expect(report.jitter == 1)
}

@Test func actionLayoutPreservesOrderAndVisibilityAcrossChanges() throws {
    let layout = PadActionLayout(order: ["custom", "removed", "paste", "custom", "shift"],
                                 hidden: ["shift", "removed"])
    let data = try JSONEncoder().encode(layout)
    let saved = try JSONDecoder().decode(PadActionLayout.self, from: data)
    let catalog = ["paste", "shift", "custom", "new"]
    let updated = saved.resolved(available: catalog)
    #expect(updated.order == ["custom", "paste", "shift", "new"])
    #expect(updated.hidden == ["shift"])
    #expect(updated.visible == ["custom", "paste", "new"])
    #expect(updated.resolved(available: catalog) == updated)
    #expect(PadActionLayout().resolved(available: catalog).visible == catalog)
    #expect(PadActionLayout(hidden: Set(catalog)).resolved(available: catalog).visible.isEmpty)
}

@Test func actionLayoutMergingPreservesInactiveScopedShortcutsAndPrunesDeleted() {
    let saved = PadActionLayout(
        order: ["paste", "custom-ag", "custom-deleted", "custom-codex", "save"],
        hidden: ["custom-ag", "custom-deleted", "save"]
    )
    let activeIDs: Set<String> = ["paste", "custom-codex", "save"]
    let knownIDs: Set<String> = ["paste", "custom-codex", "save", "custom-ag"]
    let active = PadActionLayout(order: ["custom-codex", "paste", "save"], hidden: ["paste"])

    let merged = saved.merging(active: active, activeIDs: activeIDs, knownIDs: knownIDs)
    #expect(merged.order == ["custom-codex", "paste", "save", "custom-ag"])
    #expect(merged.hidden == ["paste", "custom-ag"])
    #expect(!merged.order.contains("custom-deleted"))
    #expect(!merged.hidden.contains("custom-deleted"))
}

@Test("Mac voice activity follows host updates and clears on legacy states and disconnect")
@MainActor
func hostVoiceActivity() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(
        clientName: "Phone", defaults: defaults,
        transportFactory: { _ in transport }, browserFactory: { FakeDiscoveryBrowser() },
        autoReconnectInterval: 60, browserRetryInterval: 60
    )
    client.connect(to: makeHost("Mac"))
    try transport.emitIncoming(.helloAck(
        accepted: true, status: .authorized, hostName: "Mac",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil
    ))
    try await requireEventually { client.isConnected }
    #expect(!client.voiceInputActive)
    let doubao = PadVoiceInput(name: "豆包输入法", shortcut: "右⌥", iconPNG: Data([1, 2, 3]))
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil,
                                           voiceInput: doubao))
    try await requireEventually { client.voiceInput == doubao }
    #expect(client.voiceShortcutLabel == "右⌥")
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil,
        voiceInput: .init(name: "微信输入法", shortcut: "F6", iconPNG: Data(count: 16_385))))
    try await requireEventually { client.voiceInput == PadVoiceInput(name: "微信输入法", shortcut: "F6") }
    #expect(client.voiceShortcutLabel == "F6")
    for active: Bool? in [true, false, true, nil, true] {
        try transport.emitIncoming(.hostState(
            hostName: "Mac", appName: "Finder", bundleIdentifier: nil, voiceInputActive: active
        ))
        try await requireEventually { client.voiceInputActive == (active == true) }
        #expect(client.voiceInput == nil)
        #expect(client.voiceShortcutLabel == "F6")
        #expect(client.usesPhoneMicrophone(preferred: true) == (active != true))
        #expect(!client.usesPhoneMicrophone(preferred: false))
        if active == true {
            let start = transport.sentCommands.count
            client.togglePhoneMicrophone()
            #expect(Array(transport.sentCommands.dropFirst(start)) == [
                .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)
            ])
            #expect(!client.phoneMicrophoneActive)
            #expect(client.microphoneError == nil)
        }
    }
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil,
                                           voiceInput: .init(name: "豆包输入法", shortcut: nil)))
    try await requireEventually { client.voiceShortcutLabel == "待配置" }
    client.disconnect()
    #expect(client.voiceInput == nil)
    #expect(!client.voiceInputActive)
}

@Suite("PadClientCore Media Keys & Hardware Volume")
struct PadClientMediaVolumeTests {
    @Test("tracks host media key capability and resets it on disconnect")
    @MainActor
    func hostMediaKeyCapability() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transport = FakeClientTransport()
        let client = PadLANClient(
            clientName: "VolumePhone",
            defaults: defaults,
            transportFactory: { _ in transport },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0
        )

        #expect(!client.supportsMediaKeys)
        client.connect(to: makeHost("StudioMac"))
        try transport.emitIncoming(.helloAck(
            accepted: true, status: .authorized, hostName: "StudioMac",
            protocolVersion: PadServiceConstants.protocolVersion, reason: nil
        ))
        try await requireEventually { client.isConnected }
        #expect(!client.supportsMediaKeys)

        try transport.emitIncoming(.hostState(
            hostName: "StudioMac", appName: "Finder", bundleIdentifier: "com.apple.finder"
        ))
        try await requireEventually { client.hostFrontmostApp == "Finder" }
        let back = PadCommand.keyTap(keyCode: .leftBracket, modifiers: .command, emitModifierFlagsChanged: true)
        #expect(!client.send(.smartAction(.confirm, target: "com.apple.finder")))
        #expect(!client.send(.focusCodexComposer))
        #expect(!client.send(back))
        #expect(!client.supportsMediaKeys)
        let session = try #require(client.activeSessionID)
        var result: Bool?
        client.sendPasteImage(data: Data([1]), sessionID: session, targetBundleID: "com.apple.finder") { ok, _ in result = ok }
        #expect(result == false)

        try transport.emitIncoming(.hostState(
            hostName: "StudioMac", appName: "Music", bundleIdentifier: "com.apple.Music",
            extendedKeys: true, mediaKeys: true, imagePaste: true, bracketKeys: true, composerFocus: true, smartAction: true
        ))
        try await requireEventually { client.supportsMediaKeys }
        #expect(!client.send(.smartAction(.cancel, target: "com.apple.finder")))
        #expect(client.send(.smartAction(.confirm, target: "com.apple.Music")))
        #expect(transport.sentCommands.last == .smartAction(.confirm, target: "com.apple.Music"))
        try transport.emitIncoming(.smartActionFailed(message: "未找到弹窗。"))
        try await requireEventually { client.smartActionError == "未找到弹窗。" }
        #expect(client.send(.focusCodexComposer))
        #expect(transport.sentCommands.last == .focusCodexComposer)
        try transport.emitIncoming(.composerFocusFailed)
        try await requireEventually { client.composerFocusFailed }
        #expect(client.send(back))
        result = nil
        client.sendPasteImage(data: Data([1]), sessionID: session, targetBundleID: "com.apple.Music") { ok, _ in result = ok }
        #expect(result == nil)
        guard case let .pasteImage(id, _, _) = transport.sentCommands.last else {
            Issue.record("Missing image frame")
            return
        }
        try transport.emitIncoming(.pasteResult(requestID: id, ok: true, message: nil))
        try await requireEventually { result == true }

        #expect(!client.send(.sleepDisplay))
        #expect(!client.send(.sleepMac))
        #expect(!client.send(.wakeDisplay))
        try transport.emitIncoming(.hostState(hostName: "StudioMac", appName: "Music",
                                              bundleIdentifier: "com.apple.Music", wakeDisplay: true, sleepControl: true))
        try await requireEventually { client.supportsWakeDisplay }
        #expect(client.send(.sleepDisplay))
        #expect(client.send(.sleepMac))
        #expect(client.send(.wakeDisplay))
        #expect(transport.sentCommands.last == .wakeDisplay)

        #expect(!client.supportsFilePaste)
        try transport.emitIncoming(.hostState(hostName: "StudioMac", appName: "Music",
                                              bundleIdentifier: "com.apple.Music", filePaste: true))
        try await requireEventually { client.supportsFilePaste }
        #expect(!client.send(.wakeDisplay))
        #expect(!client.send(.sleepMac))
        result = nil
        let file = Data(repeating: 1, count: PadFileChunk.chunkBytes + 1)
        client.sendPasteFile(name: "test.pdf", data: file, sessionID: session, targetBundleID: "com.apple.Music",
                             progress: { _ in }) { ok, _ in result = ok }
        guard case let .pasteFile(first, chunk) = transport.sentCommands.last else {
            Issue.record("Missing first chunk")
            return
        }
        #expect(chunk.offset == 0)
        try transport.emitIncoming(.pasteResult(requestID: first, ok: true, message: nil))
        try await requireEventually {
            if case let .pasteFile(_, next) = transport.sentCommands.last { return next.offset == chunk.data.count }
            return false
        }
        #expect(result == nil)
        guard case let .pasteFile(last, end) = transport.sentCommands.last else { return }
        #expect(end.transferID == chunk.transferID)
        #expect(end.data == Data([1]))
        try transport.emitIncoming(.pasteResult(requestID: last, ok: true, message: nil))
        try await requireEventually { result == true }
        client.disconnect()
        #expect(!client.supportsFilePaste)
        #expect(!client.supportsImagePaste)
        #expect(!client.supportsMediaKeys)
    }

    @Test("detects volume up/down deltas and suppresses programmatic reset echoes")
    func normalDeltasAndEchoSuppression() {
        var tracker = PadHardwareVolumeTracker()
        #expect(tracker.activate(initialVolume: 0.5, now: 1.0) == nil)
        #expect(tracker.savedVolume == 0.5)
        #expect(tracker.anchorVolume == 0.5)

        let up = tracker.handleObservedVolume(0.5625, now: 1.1)
        #expect(up == .init(mediaKey: .volumeUp, resetVolume: 0.5))

        // Echo of our reset back to 0.5 must be ignored.
        let echo = tracker.handleObservedVolume(0.5, now: 1.2)
        #expect(echo == .init(mediaKey: nil, resetVolume: nil))

        let down = tracker.handleObservedVolume(0.4375, now: 1.3)
        #expect(down == .init(mediaKey: .volumeDown, resetVolume: 0.5))

        let echo2 = tracker.handleObservedVolume(0.5, now: 1.35)
        #expect(echo2 == .init(mediaKey: nil, resetVolume: nil))

        #expect(tracker.deactivate() == 0.5)
        #expect(!tracker.isActive)
        #expect(tracker.handleObservedVolume(0.8, now: 2.0) == .init(mediaKey: nil, resetVolume: nil))
    }

    @Test("clamps dead-zone volumes (0.0 and 1.0) to usable anchor and restores original on deactivate")
    func deadZoneClampingAndRestore() {
        var low = PadHardwareVolumeTracker()
        #expect(low.activate(initialVolume: 0.0, now: 10.0) == PadHardwareVolumeTracker.minAnchor)
        #expect(low.handleObservedVolume(PadHardwareVolumeTracker.minAnchor, now: 10.05) == .init(mediaKey: nil, resetVolume: nil))
        #expect(low.handleObservedVolume(PadHardwareVolumeTracker.minAnchor - 0.0625, now: 10.2) == .init(mediaKey: .volumeDown, resetVolume: PadHardwareVolumeTracker.minAnchor))
        #expect(low.deactivate() == 0.0)

        var high = PadHardwareVolumeTracker()
        #expect(high.activate(initialVolume: 1.0, now: 20.0) == PadHardwareVolumeTracker.maxAnchor)
        #expect(high.handleObservedVolume(PadHardwareVolumeTracker.maxAnchor, now: 20.05) == .init(mediaKey: nil, resetVolume: nil))
        #expect(high.handleObservedVolume(PadHardwareVolumeTracker.maxAnchor + 0.0625, now: 20.2) == .init(mediaKey: .volumeUp, resetVolume: PadHardwareVolumeTracker.maxAnchor))
        #expect(high.deactivate() == 1.0)
    }

    @Test("handles rapid consecutive presses in the same direction before reset echo arrives")
    func rapidConsecutivePresses() {
        var tracker = PadHardwareVolumeTracker()
        #expect(tracker.activate(initialVolume: 0.5, now: 1.0) == nil)
        #expect(tracker.handleObservedVolume(0.5625, now: 1.05) == .init(mediaKey: .volumeUp, resetVolume: 0.5))
        #expect(tracker.handleObservedVolume(0.625, now: 1.10) == .init(mediaKey: .volumeUp, resetVolume: 0.5))
        #expect(tracker.handleObservedVolume(0.5, now: 1.15) == .init(mediaKey: nil, resetVolume: nil))
    }

    @Test("re-anchors on route changes without emitting remote commands and expires stale reset window")
    func routeChangeAndSuppressionExpiry() {
        var tracker = PadHardwareVolumeTracker()
        #expect(tracker.activate(initialVolume: 0.4, now: 1.0) == nil)

        // Route switch (e.g., Speaker -> AirPods) at 0.0 clamps silently and updates savedVolume.
        #expect(tracker.handleRouteChange(newVolume: 0.0, now: 2.0) == PadHardwareVolumeTracker.minAnchor)
        #expect(tracker.savedVolume == 0.0)
        #expect(tracker.handleObservedVolume(PadHardwareVolumeTracker.minAnchor, now: 2.1) == .init(mediaKey: nil, resetVolume: nil))

        // After suppression window expires, a volume change equal to the old reset target is treated as a real press.
        #expect(tracker.handleObservedVolume(0.3, now: 3.0) == .init(mediaKey: .volumeUp, resetVolume: PadHardwareVolumeTracker.minAnchor))
        let afterExpiry = 3.0 + PadHardwareVolumeTracker.resetSuppressionWindow + 0.1
        #expect(tracker.handleObservedVolume(PadHardwareVolumeTracker.minAnchor, now: afterExpiry) == .init(mediaKey: .volumeDown, resetVolume: nil))
    }
}

@Suite("PadClientCore Screen Capture & Fallback")
struct PadClientScreenCaptureTests {
    @Test("Geometry helpers support window hit-test, two-point creation, resize, move clamp, and magnetic snap")
    func geometryHelpers() {
        let windows = [
            PadCaptureWindow(title: "Front", frame: PadNormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)),
            PadCaptureWindow(title: "Back", frame: PadNormalizedRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)),
        ]
        #expect(PadCaptureGeometry.hitTestWindow(at: PadNormalizedPoint(x: 0.3, y: 0.3), in: windows)?.title == "Front")
        #expect(PadCaptureGeometry.hitTestWindow(at: PadNormalizedPoint(x: 0.85, y: 0.85), in: windows)?.title == "Back")

        let drawn = PadCaptureGeometry.rectFromTwoPoints(
            PadNormalizedPoint(x: 0.7, y: 0.6),
            PadNormalizedPoint(x: 0.2, y: 0.1)
        )
        #expect(abs(drawn.x - 0.2) < 1e-6 && abs(drawn.y - 0.1) < 1e-6)
        #expect(abs(drawn.width - 0.5) < 1e-6 && abs(drawn.height - 0.5) < 1e-6)

        let moved = PadCaptureGeometry.movedRect(drawn, dx: 0.9, dy: -0.5)
        #expect(abs(moved.maxX - 1.0) < 1e-6 && abs(moved.minY - 0.0) < 1e-6)
        #expect(abs(moved.width - 0.5) < 1e-6 && abs(moved.height - 0.5) < 1e-6)

        let resized = PadCaptureGeometry.resizedRect(
            PadNormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4),
            handle: .topLeft,
            to: PadNormalizedPoint(x: 0.1, y: 0.15)
        )
        #expect(abs(resized.minX - 0.1) < 1e-6 && abs(resized.minY - 0.15) < 1e-6)
        #expect(abs(resized.maxX - 0.6) < 1e-6 && abs(resized.maxY - 0.6) < 1e-6)

        let snap = PadCaptureGeometry.snappedRect(
            PadNormalizedRect(x: 0.208, y: 0.2, width: 0.4, height: 0.4),
            to: windows,
            threshold: 0.015
        )
        #expect(snap.didSnap)
        #expect(abs(snap.rect.minX - 0.2) < 1e-6)
    }

    @Test("Fallback two-tap state machine handles anchor, heartbeat, panning Spacebar, window mode, and cancel cleanup")
    func fallbackStateMachine() {
        var machine = PadFallbackCaptureStateMachine()
        let start = machine.begin()
        #expect(start == [.keyTap(keyCode: .four, modifiers: [.command, .control, .shift], emitModifierFlagsChanged: true)])
        #expect(machine.phase == .aiming(windowMode: false))

        let anchor = machine.primaryTrigger()
        #expect(!anchor.completed)
        #expect(anchor.commands == [.mouseButton(button: .left, isDown: true)])
        #expect(machine.phase == .dragging(panning: false))
        #expect(machine.leaseHeartbeat() == [.mouseButton(button: .left, isDown: true)])

        #expect(machine.setPanning(true) == [.keyState(keyCode: .space, modifiers: [], isDown: true)])
        #expect(machine.phase == .dragging(panning: true))

        let finish = machine.primaryTrigger()
        #expect(finish.completed)
        #expect(finish.commands == [
            .keyState(keyCode: .space, modifiers: [], isDown: false),
            .mouseButton(button: .left, isDown: false),
        ])
        #expect(machine.phase == .idle)

        // Window mode click.
        _ = machine.begin()
        #expect(machine.toggleWindowMode() == [.keyTap(keyCode: .space, modifiers: [], emitModifierFlagsChanged: false)])
        let winShot = machine.primaryTrigger()
        #expect(winShot.completed)
        #expect(winShot.commands == [.mouseClick(button: .left)])

        // Cancel during panning releases Space, left mouse, and sends Escape.
        _ = machine.begin()
        _ = machine.primaryTrigger()
        _ = machine.setPanning(true)
        #expect(machine.cancel() == [
            .keyState(keyCode: .space, modifiers: [], isDown: false),
            .mouseButton(button: .left, isDown: false),
            .keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false),
        ])
        #expect(machine.phase == .idle)
    }

    @Test("Client tracks supportsScreenCapture, completes frame/commit round-trips, and fails cleanly on disconnect")
    @MainActor
    func clientScreenCaptureLifecycle() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transport = FakeClientTransport()
        let client = PadLANClient(
            clientName: "CapPhone",
            defaults: defaults,
            transportFactory: { _ in transport },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0
        )

        #expect(!client.supportsScreenCapture)
        client.connect(to: makeHost("CapMac"))
        try transport.emitIncoming(.helloAck(
            accepted: true, status: .authorized, hostName: "CapMac",
            protocolVersion: PadServiceConstants.protocolVersion, reason: nil
        ))
        try await requireEventually { client.isConnected }
        try transport.emitIncoming(.hostState(
            hostName: "CapMac", appName: "Codex", bundleIdentifier: "com.openai.codex",
            extendedKeys: true, mediaKeys: true, imagePaste: true, screenCapture: true
        ))
        try await requireEventually { client.supportsScreenCapture }

        let session = try #require(client.activeSessionID)
        var capturedResult: Result<PadCaptureFramePayload, PadCaptureClientError>?
        client.requestScreenCapture(sessionID: session) { result in
            capturedResult = result
        }
        guard case let .screenCaptureRequest(reqID, _, _) = transport.sentCommands.last else {
            Issue.record("Expected screenCaptureRequest")
            return
        }
        try transport.emitIncoming(.screenCaptureFrame(
            requestID: reqID,
            captureID: "cap-1",
            displayID: 1,
            displays: [PadCaptureDisplay(id: 1, name: "Main", pixelWidth: 1920, pixelHeight: 1080, isPrimary: true)],
            pixelWidth: 1920,
            pixelHeight: 1080,
            windows: [],
            previewJPEG: Data([0xFF, 0xD8, 0xFF])
        ))
        try await requireEventually {
            if case .success = capturedResult { return true }
            return false
        }

        var commitOutcome: PadCaptureCommitOutcome?
        client.commitScreenCapture(
            captureID: "cap-1",
            cropRect: .full,
            annotations: [],
            action: .pasteToFrontmostApp,
            targetBundleID: "com.openai.codex",
            sessionID: session
        ) { outcome in
            commitOutcome = outcome
        }
        guard case let .screenCaptureCommit(commitID, _, _, _, _, _) = transport.sentCommands.last else {
            Issue.record("Expected screenCaptureCommit")
            return
        }
        try transport.emitIncoming(.screenCaptureCommitResult(requestID: commitID, ok: true, message: nil))
        try await requireEventually { commitOutcome?.ok == true }

        // Pending request fails cleanly on disconnect.
        var permError: PadCaptureClientError?
        client.requestScreenCapture(sessionID: session) { result in
            if case let .failure(err) = result { permError = err }
        }
        guard case let .screenCaptureRequest(errReqID, _, _) = transport.sentCommands.last else {
            Issue.record("Expected second screenCaptureRequest")
            return
        }
        try transport.emitIncoming(.screenCaptureError(requestID: errReqID, reason: .permissionDenied, message: "no perm"))
        try await requireEventually {
            if case .permissionDenied = permError { return true }
            return false
        }

        var disconnectError: PadCaptureClientError?
        client.requestScreenCapture(sessionID: session) { result in
            if case let .failure(err) = result { disconnectError = err }
        }
        client.disconnect()
        #expect(!client.supportsScreenCapture)
        #expect(disconnectError == .disconnected)
    }
}

@Suite("PadNetworkIssue & Recovery")
struct PadNetworkIssueTests {
    @Test("Classifies NWError codes, string fallbacks, and host rejection messages")
    func classifiesNetworkIssues() {
        let denied = PadNetworkIssue.from(nwError: .dns(-65570), isDiscovery: true)
        #expect(denied.kind == .localNetworkDenied)
        #expect(denied.suggestsOpenSettings)
        #expect(denied.title == "未开启本地网络权限")

        let defunct = PadNetworkIssue.from(nwError: .dns(-65569), isDiscovery: true)
        #expect(defunct.kind == .transientReset)
        #expect(!defunct.suggestsOpenSettings)
        #expect(defunct.title == "搜索连接已重置")

        let netDown = PadNetworkIssue.from(nwError: .posix(.ENETDOWN), isDiscovery: false)
        #expect(netDown.kind == .networkUnavailable)
        #expect(netDown.title == "局域网暂不可用")

        let stringDenied = PadNetworkIssue.from(message: "PolicyDenied", isDiscovery: true)
        #expect(stringDenied.kind == .localNetworkDenied)

        let stringDefunct = PadNetworkIssue.from(
            message: "Network.NWError错误-65569 - Defunct",
            isDiscovery: true
        )
        #expect(stringDefunct.kind == .transientReset)

        let shortRejection = PadNetworkIssue.hostRejected(message: "已拒绝")
        #expect(shortRejection.kind == .connectionLost)
        #expect(shortRejection.title == "已拒绝")
        #expect(shortRejection.guidance == "已拒绝")

        let longRejection = PadNetworkIssue.hostRejected(message: "协议版本不兼容，请先更新 Mac 端云板后再试")
        #expect(longRejection.title == "连接未通过")
        #expect(longRejection.guidance == "协议版本不兼容，请先更新 Mac 端云板后再试")
    }

    @Test("First transient Defunct discovery error recovers silently; second consecutive failure surfaces issue")
    @MainActor
    func transientDiscoverySilentFirstRetry() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let browsers = Box<[FakeDiscoveryBrowser]>([])
        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in FakeClientTransport() },
            browserFactory: {
                let b = FakeDiscoveryBrowser(autoReady: false)
                browsers.update { $0.append(b) }
                return b
            },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 0.05,
            transientBrowserRetryInterval: 0.02
        )

        let host = makeHost("MacA")
        client.startBrowsing()
        try await requireEventually { browsers.get().count == 1 }
        browsers.get()[0].emitHosts([host])
        try await requireEventually { client.discoveredHosts.count == 1 }

        // First transient Defunct failure stays silent, clears stale hosts, and quickly retries.
        browsers.get()[0].emitState(.failed("Network.NWError -65569 - Defunct"))
        try await requireEventually { client.discoveredHosts.isEmpty && browsers.get().count >= 2 }
        #expect(client.discoveryError == nil)
        #expect(client.discoveryIssue == nil)

        // Second consecutive transient failure without `.ready` surfaces the structured issue.
        browsers.get()[1].emitState(.failedIssue(PadNetworkIssue.from(nwError: .dns(-65569), isDiscovery: true)))
        try await requireEventually {
            client.discoveryIssue?.kind == .transientReset && client.discoveryError != nil
        }

        // Manual retry clears errors immediately and creates a fresh browser.
        let countBeforeRetry = browsers.get().count
        client.retryDiscovery()
        #expect(client.discoveryError == nil)
        #expect(client.discoveryIssue == nil)
        try await requireEventually { browsers.get().count == countBeforeRetry + 1 }
    }

    @Test("Transient Defunct transport drop stays disconnected without flashing failed state")
    @MainActor
    func transientTransportDropIsSilent() async throws {
        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport()
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0
        )

        client.connect(to: makeHost("MacA"))
        try await requireEventually { transports.get().count == 1 }
        transports.get()[0].emitState(.failedIssue(PadNetworkIssue.from(nwError: .dns(-65569), isDiscovery: false)))
        try await requireEventually { client.activeSessionID == nil }
        #expect(client.connectionState == .disconnected)
        #expect(client.connectionIssue == nil)
    }

    @Test("Client handles live view capability, offer validation, targets errors, late offers, and EOF cleanup")
    @MainActor
    func liveViewClientLifecycle() async throws {
        final class FakeLiveViewReceiver: PadLiveViewReceiving, @unchecked Sendable {
            private let lock = NSLock()
            let onFirstFrameReady: @Sendable () -> Void
            let onDisconnect: @Sendable (String?) -> Void
            private(set) var started = false
            private(set) var stopped = false

            init(onFirstFrameReady: @escaping @Sendable () -> Void, onDisconnect: @escaping @Sendable (String?) -> Void) {
                self.onFirstFrameReady = onFirstFrameReady
                self.onDisconnect = onDisconnect
            }

            func start() { lock.withLock { started = true } }
            func stop() { lock.withLock { stopped = true } }
        }

        let (defaults, suite) = makeClientDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transports = Box<[FakeClientTransport]>([])
        let receivers = Box<[FakeLiveViewReceiver]>([])
        let resetEvents = Box<Int>(0)

        let capturedP2P = Box<[Bool]>([])
        let client = PadLANClient(
            clientName: "Test iPhone",
            defaults: defaults,
            transportFactory: { _ in
                let t = FakeClientTransport(
                    linkInfo: PadLinkInfo(medium: .wifiLAN, interfaceName: "en0", remoteAddress: "192.168.1.5", peerToPeerActive: false)
                )
                transports.update { $0.append(t) }
                return t
            },
            browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60.0,
            browserRetryInterval: 60.0,
            liveViewReceiverFactory: { _, _, _, _, _, _, includePeerToPeer, onFirstFrameReady, _, _, onDisconnect in
                capturedP2P.update { $0.append(includePeerToPeer) }
                let r = FakeLiveViewReceiver(onFirstFrameReady: onFirstFrameReady, onDisconnect: onDisconnect)
                receivers.update { $0.append(r) }
                return r
            }
        )
        client.liveViewSink.setHandler { event in
            if case .reset(removingDisplayedImage: true) = event {
                resetEvents.update { $0 += 1 }
            }
        }

        client.connect(to: makeHost("MacA"))
        try await requireEventually { transports.get().count == 1 }
        let transport = transports.get()[0]
        transport.emitState(.ready)
        try transport.emitIncoming(
            .helloAck(accepted: true, status: .authorized, hostName: "MacA", protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
        )
        try await requireEventually { client.isConnected }

        // Legacy hostState defaults supportsLiveView to false.
        try transport.emitIncoming(.hostState(hostName: "MacA", appName: "Finder", bundleIdentifier: "com.apple.finder"))
        try await requireEventually { client.hostFrontmostApp == "Finder" }
        #expect(!client.supportsLiveView)

        client.startLiveView(config: PadLiveViewConfig())
        if case .error = client.liveViewState {
            // expected
        } else {
            Issue.record("Expected error when host does not advertise liveView capability")
        }

        // Enable capability via hostState.
        try transport.emitIncoming(.hostState(hostName: "MacA", appName: "Codex", bundleIdentifier: "com.openai.codex", liveView: true))
        try await requireEventually { client.supportsLiveView }

        let meta = PadLiveViewMetadata(
            streamID: "stream-bad",
            target: .followFrontmost,
            resolvedTitle: "Codex",
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 10,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .streaming
        )

        // Invalid offer (port: 0) must fail cleanly instead of claiming .streaming.
        client.startLiveView(config: PadLiveViewConfig())
        let badReqID = try #require(transport.sentCommands.compactMap { cmd -> String? in
            if case let .liveViewStart(reqID, _, _) = cmd { return reqID }
            return nil
        }.last)
        try transport.emitIncoming(
            .liveViewOffer(requestID: badReqID, streamID: "stream-bad", port: 0, key: Data(repeating: 1, count: 32), metadata: meta)
        )
        try await requireEventually {
            if case .error = client.liveViewState { return true }
            return false
        }
        #expect(client.activeLiveViewStreamID == nil)

        // Valid offer stays .connecting until first frame arrives.
        let validMeta = PadLiveViewMetadata(
            streamID: "stream-abc",
            target: .followFrontmost,
            resolvedTitle: "Codex",
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 10,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .streaming
        )
        client.startLiveView(config: PadLiveViewConfig(target: .followFrontmost, quality: .balanced))
        #expect(client.liveViewState == .connecting)
        let startReqID = try #require(transport.sentCommands.compactMap { cmd -> String? in
            if case let .liveViewStart(reqID, _, _) = cmd { return reqID }
            return nil
        }.last)
        try transport.emitIncoming(
            .liveViewOffer(requestID: startReqID, streamID: "stream-abc", port: 51234, key: Data(repeating: 1, count: 32), metadata: validMeta)
        )
        try await requireEventually { client.activeLiveViewStreamID == "stream-abc" }
        #expect(client.liveViewState == .connecting)
        #expect(receivers.get().count == 1)

        receivers.get()[0].onFirstFrameReady()
        try await requireEventually { client.liveViewState == .streaming(validMeta) }

        // Targets-list error must NOT disturb the active live-view stream.
        client.requestLiveViewTargets()
        let targetsReqID = try #require(transport.sentCommands.compactMap { cmd -> String? in
            if case let .liveViewTargetsRequest(reqID) = cmd { return reqID }
            return nil
        }.last)
        try transport.emitIncoming(
            .liveViewError(requestID: targetsReqID, streamID: nil, reason: .streamFailed, message: "列表刷新失败")
        )
        try await requireEventually { client.liveViewTargetsError == "列表刷新失败" }
        #expect(client.activeLiveViewStreamID == "stream-abc")
        #expect(client.liveViewState == .streaming(validMeta))

        // Pause -> resume must flush displayed image WITHOUT invalidating receiver generation.
        let pausedMeta = PadLiveViewMetadata(
            streamID: "stream-abc",
            target: .followFrontmost,
            resolvedTitle: "Codex",
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 10,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .pausedMinimized
        )
        try transport.emitIncoming(.liveViewState(metadata: pausedMeta))
        try await requireEventually { client.liveViewState == .paused(pausedMeta) }
        try transport.emitIncoming(.liveViewState(metadata: validMeta))
        try await requireEventually { client.liveViewState == .streaming(validMeta) }

        // Stale targets response after list completion must be ignored.
        let staleItem = PadLiveViewTargetItem(id: "stale", target: .display(displayID: 1), title: "Stale")
        try transport.emitIncoming(.liveViewTargetsResponse(requestID: "old-targets-req", targets: [staleItem]))
        try await Task.sleep(for: .milliseconds(20))
        #expect(client.liveViewTargets.isEmpty)

        // Clean receiver EOF tears down active stream, resets sink, and sends .liveViewStop.
        let resetsBeforeEOF = resetEvents.get()
        receivers.get()[0].onDisconnect(nil)
        try await requireEventually { client.activeLiveViewStreamID == nil }
        #expect(resetEvents.get() > resetsBeforeEOF)
        if case .error = client.liveViewState {
            // expected
        } else {
            Issue.record("Expected error state on receiver EOF")
        }
        #expect(transport.sentCommands.contains {
            if case let .liveViewStop(sid) = $0 { return sid == "stream-abc" }
            return false
        })

        // Late offer arriving after stopLiveView() is ignored and answered with .liveViewStop.
        client.startLiveView(config: PadLiveViewConfig())
        let cancelledReqID = try #require(transport.sentCommands.compactMap { cmd -> String? in
            if case let .liveViewStart(reqID, _, _) = cmd { return reqID }
            return nil
        }.last)
        client.stopLiveView()
        let lateMeta = PadLiveViewMetadata(
            streamID: "stream-late",
            target: .followFrontmost,
            resolvedTitle: "Codex",
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 10,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .streaming
        )
        try transport.emitIncoming(
            .liveViewOffer(requestID: cancelledReqID, streamID: "stream-late", port: 51235, key: Data(repeating: 2, count: 32), metadata: lateMeta)
        )
        try await Task.sleep(for: .milliseconds(30))
        #expect(client.activeLiveViewStreamID == nil)
        #expect(receivers.get().count == 1)
        #expect(transport.sentCommands.contains {
            if case let .liveViewStop(sid) = $0 { return sid == "stream-late" }
            return false
        })

        // Disconnect resets live view state and capability.
        client.disconnect()
        #expect(!client.supportsLiveView)
        #expect(client.liveViewState == .idle)
        #expect(client.liveViewTargets.isEmpty)
    }

    @Test("App switcher capability, request filtering, oversized icon stripping, and disconnect reset")
    @MainActor
    func appSwitcherClientFlow() async throws {
        let suite = "fun.yunle.pad.tests.appswitcher.client.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let transport = FakeClientTransport()
        let client = PadLANClient(
            clientName: "iPhone", defaults: defaults,
            transportFactory: { _ in transport }, browserFactory: { FakeDiscoveryBrowser() },
            autoReconnectInterval: 60, browserRetryInterval: 60
        )
        client.connect(to: makeHost("MacA"))
        try transport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "MacA", protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
        try await requireEventually { client.isConnected }

        // Legacy hostState leaves appSwitcher disabled.
        try transport.emitIncoming(.hostState(hostName: "MacA", appName: "Finder", bundleIdentifier: "com.apple.finder"))
        try await requireEventually { client.hostFrontmostApp == "Finder" }
        #expect(!client.supportsAppSwitcher)
        #expect(!client.requestRunningApps())
        #expect(!client.activateApp(bundleIdentifier: "sh.paseo.desktop"))

        // Advertise appSwitcher capability.
        try transport.emitIncoming(.hostState(hostName: "MacA", appName: "Codex", bundleIdentifier: "com.openai.codex", appSwitcher: true))
        try await requireEventually { client.supportsAppSwitcher }

        #expect(client.requestRunningApps())
        #expect(client.isLoadingRunningApps)
        let requestID = try #require(transport.sentCommands.compactMap { cmd -> String? in
            if case let .runningAppsRequest(reqID) = cmd { return reqID }
            return nil
        }.last)

        // Mismatched requestID is ignored.
        try transport.emitIncoming(.runningAppsResponse(
            requestID: "stale-id",
            apps: [PadRunningApp(bundleIdentifier: "com.apple.Safari", name: "Safari")]
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(client.isLoadingRunningApps)
        #expect(client.runningApps.isEmpty)

        // Matching requestID updates apps and strips oversized icon (> 16_384 bytes).
        try transport.emitIncoming(.runningAppsResponse(
            requestID: requestID,
            apps: [
                PadRunningApp(bundleIdentifier: "sh.paseo.desktop", name: "Paseo", iconPNG: Data(repeating: 7, count: 20_000)),
                PadRunningApp(bundleIdentifier: "com.openai.codex", name: "Codex", isFrontmost: true, iconPNG: Data(repeating: 3, count: 128)),
            ]
        ))
        try await requireEventually { !client.isLoadingRunningApps && client.runningApps.count == 2 }
        #expect(client.runningApps[0].bundleIdentifier == "sh.paseo.desktop")
        #expect(client.runningApps[0].iconPNG == nil)
        #expect(client.runningApps[1].iconPNG?.count == 128)

        #expect(client.activateApp(bundleIdentifier: "  sh.paseo.desktop  "))
        try await requireEventually {
            transport.sentCommands.contains(.activateApp(bundleIdentifier: "sh.paseo.desktop"))
        }

        // Disconnect clears all app switcher state.
        client.disconnect()
        #expect(!client.supportsAppSwitcher)
        #expect(client.runningApps.isEmpty)
        #expect(!client.isLoadingRunningApps)
    }
}

@Test @MainActor func backspaceFiresImmediatelyAndNeverAddsAReleaseTap() async throws {
    let controller = PadRepeatablePressController(initialDelay: .milliseconds(25), repeatInterval: .milliseconds(15))
    let session = UUID()
    var events: [UUID?] = []
    controller.pressBegan(sessionID: session, inBounds: true, firesOnPress: true) { events.append($0) }
    #expect(events == [session])
    controller.pressEnded(inBounds: true) { events.append($0) }
    #expect(events == [session])
    controller.pressBegan(sessionID: session, inBounds: true, firesOnPress: true) { events.append($0) }
    #expect(events.count == 2)
    try await requireEventually { events.count >= 4 }
    controller.dragChanged(inBounds: false)
    let stopped = events.count
    controller.pressEnded(inBounds: true) { events.append($0) }
    try await Task.sleep(for: .milliseconds(50))
    #expect(events.count == stopped)
    controller.pressBegan(sessionID: session, inBounds: true) { events.append($0) }
    #expect(events.count == stopped)
    controller.pressEnded(inBounds: true) { events.append($0) }
    #expect(events.count == stopped + 1)
}

@Test @MainActor func codexNavigationSendsNumberKeysOnlyToOriginalSession() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(
        clientName: "Phone", defaults: defaults,
        transportFactory: { _ in transport }, browserFactory: { FakeDiscoveryBrowser() },
        autoReconnectInterval: 60, browserRetryInterval: 60
    )
    client.connect(to: makeHost("Mac"))
    try transport.emitIncoming(.helloAck(
        accepted: true, status: .authorized, hostName: "Mac",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil
    ))
    try await requireEventually { client.isConnected }
    let session = try #require(client.activeSessionID)
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Codex",
                                         bundleIdentifier: "com.openai.codex", extendedKeys: true))
    try await requireEventually { client.supportsExtendedKeys }
    let choices = PadAppProfile.codexChatPresets + PadAppProfile.codexRecentPresets
    for (index, choice) in choices.enumerated() {
        #expect(client.sendCodexNavigation(choice, sessionID: session))
        let expected: PadModifierFlags = index < 9 ? .command : [.command, .option]
        #expect(transport.sentCommands.last == .keyTap(keyCode: choice.key, modifiers: expected,
                                                       emitModifierFlagsChanged: true))
    }
    #expect(!client.sendCodexNavigation(choices[0], sessionID: UUID()))
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Finder",
                                         bundleIdentifier: "com.apple.finder", extendedKeys: true))
    try await requireEventually { client.hostFrontmostApp == "Finder" }
    #expect(!client.sendCodexNavigation(choices[0], sessionID: session))
    client.disconnect()
}

@Test @MainActor func focusNavigationCapabilityCommandsAndReset() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(
        clientName: "Phone", defaults: defaults,
        transportFactory: { _ in transport }, browserFactory: { FakeDiscoveryBrowser() },
        autoReconnectInterval: 60, browserRetryInterval: 60
    )
    client.connect(to: makeHost("Mac"))
    try transport.emitIncoming(.helloAck(
        accepted: true, status: .authorized, hostName: "Mac",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil
    ))
    try await requireEventually { client.isConnected }

    try transport.emitIncoming(.hostState(
        hostName: "Mac", appName: "Finder", bundleIdentifier: "com.apple.finder", focusNavigation: true
    ))
    try await requireEventually { client.supportsFocusNavigation }

    client.startFocusNavigation()
    client.moveFocus(.down)
    client.jumpFocusToInput()
    client.activateFocusedElement()
    client.refreshFocusNavigation()
    #expect(transport.sentCommands.contains(.focusNavStart))
    #expect(transport.sentCommands.contains(.focusNavMove(direction: .down)))
    #expect(transport.sentCommands.contains(.focusNavJumpToInput))
    #expect(transport.sentCommands.contains(.focusNavActivate))
    #expect(transport.sentCommands.contains(.focusNavRefresh))

    let active = PadFocusNavState(
        status: .active,
        appName: "Finder",
        current: PadFocusElementSummary(title: "确定", role: .button, index: 0, totalCount: 4)
    )
    try transport.emitIncoming(.focusNavState(active))
    try await requireEventually { client.focusNavState == active }
    #expect(client.focusBoundaryTick == 0)

    let boundary = PadFocusNavState(
        status: .active,
        appName: "Finder",
        current: PadFocusElementSummary(title: "确定", role: .button, index: 0, totalCount: 4),
        boundaryHit: true
    )
    try transport.emitIncoming(.focusNavState(boundary))
    try await requireEventually { client.focusBoundaryTick == 1 }
    try transport.emitIncoming(.focusNavState(boundary))
    try await requireEventually { client.focusBoundaryTick == 2 }

    client.stopFocusNavigation()
    #expect(client.focusNavState == .inactive)
    #expect(transport.sentCommands.contains(.focusNavStop))

    client.disconnect()
    #expect(!client.supportsFocusNavigation)
    #expect(client.focusNavState == .inactive)
    #expect(client.focusBoundaryTick == 0)
}

@Test("Dialog dismissal stays local, survives refresh and does not suppress the next dialog")
@MainActor
private func dialogPromptLifecycle() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(clientName: "Test", defaults: defaults,
                              transportFactory: { _ in transport }, browserFactory: { FakeDiscoveryBrowser() },
                              autoReconnectInterval: 60, browserRetryInterval: 60)
    client.connect(to: makeHost())
    try transport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "Mac",
                                         protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try await requireEventually { client.isConnected }
    let session = try #require(client.activeSessionID)
    let bundle = "example.app"
    #expect(!client.send(.dialogProbe(request: UUID())))
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "App", bundleIdentifier: bundle,
                                          dialogPrompts: true))
    try await requireEventually { client.supportsDialogPrompts }
    func probes() -> [UUID] {
        transport.sentCommands.compactMap {
            if case let .dialogProbe(request) = $0 { return request }
            return nil
        }
    }
    let first = PadDialogPrompt(id: UUID(), bundleID: bundle, summary: "Example", confirm: "允许", cancel: "取消")
    let second = PadDialogPrompt(id: UUID(), bundleID: bundle, summary: "Example", confirm: "下一步", cancel: nil)
    let observer = Task { await client.observeDialogs(session: session) }
    defer { observer.cancel() }
    try await requireEventually { probes().count == 1 }
    try transport.emitIncoming(.dialogState(request: probes()[0], prompt: first))
    try await requireEventually { client.dialogPrompt == first }
    client.ignoreDialog(first.id)
    #expect(client.dialogPrompt == nil)
    #expect(!client.send(.dialogReply(id: first.id, action: .cancel)))
    try await requireEventually({ probes().count >= 2 }, timeoutMs: 3000)
    try transport.emitIncoming(.dialogState(request: probes()[1], prompt: first))
    try await requireEventually({ probes().count >= 3 }, timeoutMs: 3000)
    #expect(client.dialogPrompt == nil)
    #expect(!transport.sentCommands.contains { if case .dialogReply = $0 { true } else { false } })
    try transport.emitIncoming(.dialogState(request: probes()[2], prompt: second))
    try await requireEventually { client.dialogPrompt == second }
    #expect(!client.send(.dialogReply(id: first.id, action: .confirm)))
    #expect(!client.send(.dialogReply(id: second.id, action: .cancel)))
    #expect(client.send(.dialogReply(id: second.id, action: .confirm)))
    #expect(client.dialogPrompt == nil)
    #expect(!client.send(.dialogReply(id: second.id, action: .confirm)))
    client.disconnect()
    #expect(!client.supportsDialogPrompts)
}



final class InMemoryTestDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: Any] = [:]

    override init?(suiteName suitename: String?) {
        super.init(suiteName: suitename)
    }

    override func object(forKey defaultName: String) -> Any? {
        lock.withLock { store[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { store[defaultName] = value }
    }

    override func set(_ value: Bool, forKey defaultName: String) {
        lock.withLock { store[defaultName] = value }
    }

    override func set(_ value: Int, forKey defaultName: String) {
        lock.withLock { store[defaultName] = value }
    }

    override func set(_ value: Double, forKey defaultName: String) {
        lock.withLock { store[defaultName] = value }
    }

    override func removeObject(forKey defaultName: String) {
        _ = lock.withLock { store.removeValue(forKey: defaultName) }
    }

    override func removePersistentDomain(forName domainName: String) {
        lock.withLock { store.removeAll() }
    }

    override func synchronize() -> Bool { true }
}

func makeInMemoryTestDefaults(suite: String) -> UserDefaults {
    InMemoryTestDefaults(suiteName: suite)!
}

func cleanupTestDefaults(_ defaults: UserDefaults, suite: String) {
    defaults.removePersistentDomain(forName: suite)
}

@Test("Saved Macs migrate after authorization, follow renames and reject unexpected replacements")
@MainActor
func savedHostIdentity() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    defaults.set("Office", forKey: PadLANClient.lastHostNameKey)
    let transports = Box<[FakeClientTransport]>([])
    func makeClient() -> PadLANClient {
        PadLANClient(clientName: "Test", defaults: defaults, transportFactory: { _ in
            let t = FakeClientTransport()
            transports.update { $0.append(t) }
            return t
        }, browserFactory: { FakeDiscoveryBrowser() })
    }
    let client = makeClient()
    let legacy = try #require(client.savedHosts.first)
    #expect(client.layoutHostID == legacy.id)
    let macID = UUID()
    func authorize(_ name: String, _ id: UUID) throws {
        client.connect(to: makeHost(name))
        let transport = try #require(transports.get().last)
        try transport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: name,
                                              protocolVersion: PadServiceConstants.protocolVersion, reason: nil, hostID: id))
    }
    try authorize("Office", macID)
    try await requireEventually { client.isConnected }
    #expect(client.layoutHostID == legacy.id)
    client.connect(to: makeHost("Other"))
    try #require(transports.get().last).emitIncoming(.helloAck(accepted: false, status: .pendingApproval,
        hostName: "Other", protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try await requireEventually { if case .awaitingApproval = client.connectionState { true } else { false } }
    #expect(client.savedHosts.map(\.name) == ["Office"])
    try authorize("Renamed", macID)
    try await requireEventually { client.isConnected }
    #expect(client.layoutHostID == legacy.id)
    #expect(client.savedHosts.map(\.name) == ["Renamed"])
    try authorize("Renamed", UUID())
    try await requireEventually { if case .failed = client.connectionState { true } else { false } }
    #expect(client.savedHosts.first?.installationID == macID)
    #expect(makeClient().savedHosts == client.savedHosts)
}

@Test("Targeted wake preserves the current session unless switching is explicitly requested")
@MainActor
func wakeAnotherMac() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    defaults.set("Home", forKey: PadLANClient.lastHostNameKey)
    let transports = Box<[FakeClientTransport]>([])
    let client = PadLANClient(clientName: "Test", defaults: defaults, transportFactory: { _ in
        let t = FakeClientTransport()
        transports.update { $0.append(t) }
        return t
    }, browserFactory: { FakeDiscoveryBrowser() })
    let home = try #require(client.savedHosts.first)
    client.connect(to: makeHost("Work"))
    let workTransport = try #require(transports.get().last)
    try workTransport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "Work",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try await requireEventually { client.isConnected }
    let work = try #require(client.savedHosts.first)
    #expect(client.savedHosts.map(\.name) == ["Work", "Home"])
    var names: [String] = []
    client.networkWake = { names.append($0) }
    let session = client.activeSessionID
    client.wakeOnly(home)
    try await requireEventually { client.standaloneWakeID == nil }
    #expect(names == ["Home"])
    #expect(client.activeSessionID == session && client.isConnected)
    #expect(client.layoutHostID == work.id)
    #expect(!workTransport.sentCommands.contains(.wakeDisplay))
    client.networkWake = { name in
        names.append(name)
        try await Task.sleep(for: .seconds(10))
    }
    client.wakeAndConnect(to: home)
    try await requireEventually { names.count == 2 }
    #expect(names == ["Home", "Home"])
    #expect(client.wakeTargetName == "Home")
    #expect(workTransport.isCancelled)
    #expect(client.layoutHostID == work.id)
    let homeTransport = try #require(transports.get().last)
    try homeTransport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "Home",
        protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try await requireEventually { client.isConnected && client.layoutHostID == home.id }
    #expect(client.savedHosts.map(\.name) == ["Home", "Work"])
    client.forget(work)
    #expect(client.isConnected && client.savedHosts == [home])
    client.forget(home)
    #expect(!client.isConnected && client.savedHosts.isEmpty)
    #expect(defaults.string(forKey: PadLANClient.lastHostNameKey) == nil)
    client.wakeOnly(home)
    client.wakeAndConnect(to: work)
    #expect(client.standaloneWakeID == nil && client.wakeAttempt == nil)
}

@Test("Wake-only discovery cannot silently reconnect the last Mac")
@MainActor
func standaloneWakeDoesNotReconnect() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    defaults.set("Office", forKey: PadLANClient.lastHostNameKey)
    let browser = FakeDiscoveryBrowser()
    let client = PadLANClient(clientName: "Test", defaults: defaults,
                              transportFactory: { _ in FakeClientTransport() }, browserFactory: { browser })
    let host = try #require(client.savedHosts.first)
    client.startBrowsing()
    client.networkWake = { name in browser.emitHosts([makeHost(name), makeHost(name)]) }
    client.wakeOnly(host)
    try await requireEventually { client.standaloneWakeID == nil && !client.discoveredHosts.isEmpty }
    #expect(client.discoveredHosts.count == 1)
    #expect(client.activeSessionID == nil)
    client.connect(to: makeHost("Office"))
    #expect(client.activeSessionID != nil)
    client.disconnect()
}

@Test @MainActor func codexNavigationFetchesPreviousTailWithoutOpeningPicker() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let transport = FakeClientTransport()
    let client = PadLANClient(clientName: "Phone", defaults: defaults, transportFactory: { _ in transport },
                              browserFactory: { FakeDiscoveryBrowser() })
    client.connect(to: makeHost("Mac"))
    try transport.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "Mac",
                                          protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try transport.emitIncoming(.hostState(hostName: "Mac", appName: "Codex", bundleIdentifier: "com.openai.codex",
                                          codexThreads: true, codexSelection: true))
    try await requireEventually { client.supportsCodexSelection }
    let browser = client.codexBrowser
    let a = UUID(), b = UUID()
    func row(_ project: UUID, _ time: Double) -> PadCodexThread {
        PadCodexThread(id: UUID(), projectID: project, project: "P", title: "\(time)",
                       updatedAt: Date(timeIntervalSince1970: time))
    }
    func requests(_ project: UUID?) -> [UUID] {
        transport.sentCommands.compactMap {
            guard case let .codexList(token, _, scope) = $0, scope == project else { return nil }
            return token
        }
    }
    let a1 = row(a, 50), b1 = row(b, 40), b2 = row(b, 30), a2 = row(a, 10)
    let token = try #require(browser.beginSelection())
    try transport.emitIncoming(.codexSelection(request: token, thread: b1))
    try await requireEventually { !requests(nil).isEmpty && !requests(b).isEmpty }
    let list = try #require(requests(nil).first)
    let current = try #require(requests(b).first)
    try transport.emitIncoming(.codexPage(request: list, threads: [a1, b1, b2], hasMore: true, error: nil))
    try transport.emitIncoming(.codexPage(request: current, threads: [b1, b2], hasMore: false, error: nil))
    try await requireEventually { !requests(a).isEmpty }
    let previous = try #require(requests(a).first)
    try transport.emitIncoming(.codexPage(request: previous, threads: [a1, a2], hasMore: false, error: nil))
    try await requireEventually { browser.neighbor(.up) == a2 }
    #expect(browser.neighbor(.down) == b2)
    #expect(requests(nil).count == 1)
    client.disconnect()
}

@Test("Manual discovery retry tracks refresh state and refreshDiscovery awaits completion")
@MainActor
func retryDiscoveryRefreshLifecycle() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let browsers = Box<[FakeDiscoveryBrowser]>([])
    let client = PadLANClient(
        clientName: "Test",
        defaults: defaults,
        transportFactory: { _ in FakeClientTransport() },
        browserFactory: {
            let b = FakeDiscoveryBrowser()
            browsers.update { $0.append(b) }
            return b
        },
        discoveryRefreshDuration: .milliseconds(60)
    )
    #expect(!client.isRefreshingDiscovery)
    #expect(client.discoveryRefreshRevision == 0)

    client.retryDiscovery()
    #expect(client.isRefreshingDiscovery)
    #expect(client.discoveryRefreshRevision == 1)
    try await requireEventually { !client.isRefreshingDiscovery }
    #expect(browsers.get().count == 1)

    await client.refreshDiscovery()
    #expect(!client.isRefreshingDiscovery)
    #expect(client.discoveryRefreshRevision == 2)
    #expect(browsers.get().count == 2)
}

@Test("Discovery waiting issue surfaces local network denial without recreating the browser")
@MainActor
func discoveryWaitingIssueSurfacesWithoutCancellingBrowser() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let browsers = Box<[FakeDiscoveryBrowser]>([])
    let client = PadLANClient(
        clientName: "Test",
        defaults: defaults,
        transportFactory: { _ in FakeClientTransport() },
        browserFactory: {
            let b = FakeDiscoveryBrowser(autoReady: false)
            browsers.update { $0.append(b) }
            return b
        },
        browserRetryInterval: 60.0,
        discoveryRefreshDuration: .seconds(5)
    )

    client.retryDiscovery()
    #expect(client.isRefreshingDiscovery)
    try await requireEventually { browsers.get().count == 1 }
    let browser = browsers.get()[0]
    browser.emitHosts([makeHost("MacA")])
    try await requireEventually { client.discoveredHosts.count == 1 }

    let deniedIssue = PadNetworkIssue.from(nwError: .dns(-65570), isDiscovery: true)
    browser.emitState(.waitingIssue(deniedIssue))
    try await requireEventually {
        client.discoveryIssue?.kind == .localNetworkDenied
            && client.discoveryError == deniedIssue.technicalDetail
            && client.discoveredHosts.isEmpty
            && !client.isRefreshingDiscovery
    }
    #expect(!browser.isCancelled)
    #expect(browsers.get().count == 1)

    browser.emitState(.ready)
    try await requireEventually { client.discoveryIssue == nil && client.discoveryError == nil }
    #expect(browsers.get().count == 1)
}

@Test("LAN-first connection falls back to AWDL on pre-ready failure or timeout; AWDL-only connects directly")
@MainActor
func autoRoutingFallsBackToPeerToPeer() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }

    let attempts = Box<[(String, Bool)]>([])
    let transports = Box<[FakeClientTransport]>([])
    let client = PadLANClient(
        clientName: "Test",
        defaults: defaults,
        transportFactory: { host in
            attempts.update { $0.append((host.name, host.prefersPeerToPeer)) }
            let t = FakeClientTransport(autoReady: false)
            transports.update { $0.append(t) }
            return t
        },
        browserFactory: { FakeDiscoveryBrowser() },
        autoReconnectInterval: 60.0,
        browserRetryInterval: 60.0,
        lanFallbackTimeout: .milliseconds(80)
    )

    // 1. Pre-ready failure on LAN immediately falls back to AWDL.
    let lanHost = makeHost("OfficeMac")
    client.connect(to: lanHost)
    try await requireEventually { transports.get().count == 1 }
    #expect(attempts.get().last?.1 == false)

    transports.get()[0].emitState(.failed("network unreachable"))
    try await requireEventually { transports.get().count == 2 }
    #expect(attempts.get().last?.1 == true)

    // 2. Stalled LAN attempt automatically falls back to AWDL after timeout.
    client.connect(to: lanHost)
    try await requireEventually { transports.get().count == 3 }
    #expect(attempts.get().last?.1 == false)
    try await requireEventually({ transports.get().count == 4 }, timeoutMs: 1000)
    #expect(attempts.get().last?.1 == true)

    // 3. AWDL-only host skips LAN attempt and connects with peer-to-peer directly.
    let awdlHost = PadDiscoveredHost(
        name: "FieldMac",
        endpoint: .service(name: "FieldMac", type: PadServiceConstants.bonjourTCPType, domain: "local.", interface: nil),
        prefersPeerToPeer: true
    )
    client.connect(to: awdlHost)
    try await requireEventually { transports.get().count == 5 }
    #expect(attempts.get().last?.0 == "FieldMac")
    #expect(attempts.get().last?.1 == true)
    client.disconnect()
}

@Test("Direct fallback preserves the address, port, and Windows identity for saved connections")
@MainActor
func directFallbackRetainsSavedEndpoint() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let attempts = Box<[(PadDiscoveredHost, FakeClientTransport)]>([])
    let client = PadLANClient(
        clientName: "Test",
        defaults: defaults,
        transportFactory: { host in
            let transport = FakeClientTransport(autoReady: false)
            attempts.update { $0.append((host, transport)) }
            return transport
        },
        browserFactory: { FakeDiscoveryBrowser() },
        lanFallbackTimeout: .seconds(5)
    )
    defer { client.disconnect() }

    client.connectDirect(host: " 192.0.2.8 ", port: 4567, displayName: "Office")
    let (initial, first) = try #require(attempts.get().first)
    #expect(!initial.prefersPeerToPeer)
    first.emitState(.failedIssue(.from(message: "network unreachable", isDiscovery: false)))
    try await requireEventually { attempts.get().count == 2 }
    let (retry, second) = attempts.get()[1]
    #expect(retry.endpoint == initial.endpoint)
    #expect(retry.prefersPeerToPeer)
    second.emitState(.ready)
    try second.emitIncoming(.helloAck(accepted: true, status: .authorized, hostName: "PC",
                                       protocolVersion: PadServiceConstants.protocolVersion, reason: nil))
    try second.emitIncoming(.hostState(hostName: "PC", appName: "Code", bundleIdentifier: "win:code.exe"))
    try await requireEventually { client.savedHosts.first?.isWindows == true }
    let saved = try #require(client.savedHosts.first)
    #expect(saved.name == "Office")
    #expect(saved.directHost == "192.0.2.8")
    #expect(saved.directPort == 4567)
    client.disconnect()
    client.connect(toSaved: saved)
    try #require(attempts.get().count == 3)
    #expect(attempts.get()[2].0.endpoint == initial.endpoint)
}

@Test("Connected non-AWDL session pauses background browsing until host picker opens or disconnects")
@MainActor
func autoPausesBrowsingOnNonPeerToPeerLink() async throws {
    let (defaults, suite) = makeClientDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }

    let browsers = Box<[FakeDiscoveryBrowser]>([])
    let transports = Box<[FakeClientTransport]>([])
    let client = PadLANClient(
        clientName: "Test",
        defaults: defaults,
        transportFactory: { _ in
            let t = FakeClientTransport(
                linkInfo: PadLinkInfo(medium: .usbOrWired, interfaceName: "en9", remoteAddress: "fe80::2", peerToPeerActive: false)
            )
            transports.update { $0.append(t) }
            return t
        },
        browserFactory: {
            let b = FakeDiscoveryBrowser()
            browsers.update { $0.append(b) }
            return b
        },
        autoReconnectInterval: 60.0,
        browserRetryInterval: 60.0,
        keepBrowsingWhileConnected: false
    )

    client.startBrowsing()
    try await requireEventually { browsers.get().count == 1 }
    #expect(!client.isBrowsingPausedForLink)

    let host = makeHost("DeskMac")
    client.connect(to: host)
    try await requireEventually { transports.get().count == 1 }
    try transports.get()[0].emitIncoming(
        .helloAck(accepted: true, status: .authorized, hostName: host.name, protocolVersion: PadServiceConstants.protocolVersion, reason: nil)
    )
    try await requireEventually { client.isConnected && client.isBrowsingPausedForLink }
    #expect(browsers.get()[0].isCancelled)

    // Opening the host picker resumes browsing; closing pauses it again.
    client.setHostPickerOpen(true)
    try await requireEventually { !client.isBrowsingPausedForLink && browsers.get().count == 2 }
    client.setHostPickerOpen(false)
    try await requireEventually { client.isBrowsingPausedForLink && browsers.get()[1].isCancelled }

    // Disconnecting immediately resumes browsing.
    client.disconnect()
    try await requireEventually { !client.isBrowsingPausedForLink && browsers.get().count == 3 }
}
