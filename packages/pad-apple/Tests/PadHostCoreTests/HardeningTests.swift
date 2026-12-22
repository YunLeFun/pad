#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Network
import Testing
@testable import PadClientCore
@testable import PadControlTransport
@testable import PadHostCore
@testable import PadLiveViewTransport
@testable import PadProtocol

// MARK: - In-memory paired transport for end-to-end encrypted control channel tests

private final class PairedHostTransport: PadHostSessionTransport, @unchecked Sendable {
    var onSendToClient: (@Sendable (Data) -> Void)?
    var onClose: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _sentRawFrames: [Data] = []
    private var _closed = false

    var sentRawFrames: [Data] { lock.withLock { _sentRawFrames } }
    var isClosed: Bool { lock.withLock { _closed } }

    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void) {
        lock.withLock { _sentRawFrames.append(data) }
        onSendToClient?(data)
        completion(nil)
    }

    func close() {
        lock.withLock { _closed = true }
        onClose?()
    }
}

private final class PairedClientTransport: PadClientTransport, @unchecked Sendable {
    var onSendToServer: (@Sendable (Data) -> Void)?
    var onCancel: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var _sentRawFrames: [Data] = []
    private var _receiveHandler: (@Sendable (Data?, Bool, String?) -> Void)?
    private var _pending: [Data] = []
    private var _cancelled = false

    var sentRawFrames: [Data] { lock.withLock { _sentRawFrames } }

    func start(queue: DispatchQueue, onStateChange: @escaping @Sendable (PadClientTransportState) -> Void) {
        onStateChange(.ready)
    }

    func send(data: Data, completion: @escaping @Sendable (String?) -> Void) {
        lock.withLock { _sentRawFrames.append(data) }
        onSendToServer?(data)
        completion(nil)
    }

    func receive(handler: @escaping @Sendable (Data?, Bool, String?) -> Void) {
        let buffered: Data? = lock.withLock {
            if !_pending.isEmpty {
                return _pending.removeFirst()
            }
            _receiveHandler = handler
            return nil
        }
        if let buffered {
            handler(buffered, false, nil)
        }
    }

    func deliverFromServer(_ data: Data) {
        let handler: (@Sendable (Data?, Bool, String?) -> Void)? = lock.withLock {
            if let current = _receiveHandler {
                _receiveHandler = nil
                return current
            }
            _pending.append(data)
            return nil
        }
        handler?(data, false, nil)
    }

    func cancel() {
        lock.withLock {
            _cancelled = true
            _receiveHandler = nil
            _pending.removeAll()
        }
        onCancel?()
    }
}

private final class SilentBrowser: PadDiscoveryBrowser, @unchecked Sendable {
    func start(
        queue: DispatchQueue,
        onResultsChange: @escaping @Sendable ([PadDiscoveredHost]) -> Void,
        onStateChange: @escaping @Sendable (PadDiscoveryState) -> Void
    ) {
        onStateChange(.ready)
    }
    func cancel() {}
}

private final class HardeningExecutor: PadCommandExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [PadCommand] = []
    private var _releaseCount = 0

    var commands: [PadCommand] { lock.withLock { _commands } }
    var releaseCount: Int { lock.withLock { _releaseCount } }

    func execute(_ command: PadCommand) -> PadCommandExecutionResult {
        lock.withLock { _commands.append(command) }
        return PadCommandExecutionResult(ok: true)
    }

    func releaseTransientInputState() {
        lock.withLock { _releaseCount += 1 }
    }
}

private final class FakeLeaseLiveViewSession: PadLiveViewHostSession, @unchecked Sendable {
    let streamID: String
    let port: UInt16 = 54321
    let key: Data = Data(repeating: 0xAB, count: 32)
    let currentSnapshot: PadLiveViewHostSnapshot

    init(streamID: String) {
        self.streamID = streamID
        let meta = PadLiveViewMetadata(
            streamID: streamID,
            target: .display(displayID: 1),
            resolvedTitle: "Main",
            resolvedBundleID: "com.example.app",
            resolvedWindowID: 42,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .streaming,
            statusMessage: nil
        )
        self.currentSnapshot = PadLiveViewHostSnapshot(metadata: meta, globalFrame: CGRect(x: 0, y: 0, width: 1280, height: 800))
    }

    func update(config: PadLiveViewConfig) async {}
    func notifyFrontmostAppChanged() async {}
    func requestKeyframe() {}
    func stop() {}
}

private final class FakeLeaseLiveViewProvider: PadLiveViewProviding, @unchecked Sendable {
    var hasScreenCapturePermission: Bool { true }
    func requestScreenCapturePermission() -> Bool { true }
    func listTargets() async throws -> [PadLiveViewTargetItem] { [] }
    func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession {
        FakeLeaseLiveViewSession(streamID: streamID)
    }
}

@MainActor
private func waitUntil(
    _ condition: @MainActor () -> Bool,
    timeoutMs: Int = 1_500,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1_000)
    while !condition(), Date() < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition(), sourceLocation: sourceLocation)
}

@Suite("ControlChannel & Security Hardening")
struct ControlChannelHardeningTests {
    @Test("End-to-end encrypted handshake pins client identity and encrypts commands; reconnect skips approval")
    @MainActor
    func encryptedHandshakePinningAndReconnect() async throws {
        let suite = "fun.yunle.pad.security.tests.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let clientSuite = "fun.yunle.pad.security.client.\(UUID().uuidString)"
        let clientDefaults = makeInMemoryTestDefaults(suite: clientSuite)
        defer { cleanupTestDefaults(clientDefaults, suite: clientSuite) }

        let executor = HardeningExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "SecureMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )
        let identity = ControlIdentity()
        let host = PadDiscoveredHost(
            name: "SecureMac",
            endpoint: .service(name: "SecureMac", type: PadServiceConstants.bonjourTCPType, domain: "local", interface: nil)
        )

        final class PairBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _client: PairedClientTransport?
            private var _host: PairedHostTransport?
            var client: PairedClientTransport? {
                get { lock.withLock { _client } }
                set { lock.withLock { _client = newValue } }
            }
            var host: PairedHostTransport? {
                get { lock.withLock { _host } }
                set { lock.withLock { _host = newValue } }
            }
        }
        let pairBox = PairBox()

        let makeClient = { (customIdentity: ControlIdentity, defaultsToUse: UserDefaults) in
            PadLANClient(
                clientName: "Secure iPhone",
                defaults: defaultsToUse,
                transportFactory: { _ in
                    let ct = PairedClientTransport()
                    let ht = PairedHostTransport()
                    let sid = UUID()
                    _ = MainActor.assumeIsolated {
                        server.registerSession(id: sid, transport: ht)
                    }
                    ht.onSendToClient = { data in
                        ct.deliverFromServer(data)
                    }
                    ct.onSendToServer = { data in
                        Task { @MainActor in
                            server.receiveData(data, from: sid)
                        }
                    }
                    pairBox.client = ct
                    pairBox.host = ht
                    return ct
                },
                browserFactory: { SilentBrowser() },
                identity: customIdentity
            )
        }

        // 1. Initial pairing with new encrypted client -> pendingApproval -> approve -> pinned identityPublicKey.
        let client1 = makeClient(identity, clientDefaults)
        client1.connect(to: host)
        try await waitUntil { server.pendingDevice != nil }
        #expect(!client1.isConnected)
        #expect(client1.isControlChannelEncrypted)

        server.approvePendingDevice()
        try await waitUntil { client1.isConnected }
        #expect(server.isControlChannelEncrypted)
        #expect(server.trustedDevices.count == 1)
        #expect(server.trustedDevices[0].identityPublicKey == identity.publicKey)

        // Verify wire bytes for commands are NOT plaintext JSON containing "keyTap".
        let sentCountBefore = pairBox.client?.sentRawFrames.count ?? 0
        #expect(client1.send(.keyTap(keyCode: .space, modifiers: [], emitModifierFlagsChanged: false)))
        try await waitUntil { executor.commands.contains(.keyTap(keyCode: .space, modifiers: [], emitModifierFlagsChanged: false)) }
        let newFrames = (pairBox.client?.sentRawFrames ?? []).dropFirst(sentCountBefore)
        #expect(!newFrames.isEmpty)
        for frame in newFrames {
            let text = String(decoding: frame, as: UTF8.self)
            #expect(!text.contains("keyTap"))
        }

        client1.disconnect()
        try await waitUntil { !client1.isConnected }

        // 2. Reconnect with the same pinned identity succeeds immediately without re-approval.
        let client2 = makeClient(identity, clientDefaults)
        client2.connect(to: host)
        try await waitUntil { client2.isConnected }
        #expect(server.pendingDevice == nil)
        #expect(server.isControlChannelEncrypted)
        #expect(client2.isControlChannelEncrypted)
        client2.disconnect()

        // 3. Spoofing the same clientID with a DIFFERENT identityPublicKey is rejected!
        let attackerIdentity = ControlIdentity()
        let clientAttacker = makeClient(attackerIdentity, clientDefaults)
        clientAttacker.connect(to: host)
        try await waitUntil {
            if case .failed = clientAttacker.connectionState { return true }
            return false
        }
        #expect(!clientAttacker.isConnected)
        #expect(pairBox.host?.isClosed == true)

        // 4. Plaintext downgrade attack (pinned clientID sends legacy hello without keys) is rejected!
        let downgradeTransport = PairedHostTransport()
        let downgradeID = UUID()
        server.registerSession(id: downgradeID, transport: downgradeTransport)
        server.handleIncomingCommand(
            .hello(clientID: client1.clientID, clientName: "Downgrade", protocolVersion: PadServiceConstants.protocolVersion),
            from: downgradeID
        )
        try await waitUntil { downgradeTransport.isClosed }
        #expect(server.pendingDevice == nil)

        // 5. Tampered encrypted frame disconnects the session.
        let tamperClient = makeClient(identity, clientDefaults)
        tamperClient.connect(to: host)
        try await waitUntil { tamperClient.isConnected }
        let bogus = Data(repeating: 0x55, count: 44)
        var beLen = UInt32(bogus.count).bigEndian
        var framed = Data()
        withUnsafeBytes(of: &beLen) { framed.append(contentsOf: $0) }
        framed.append(bogus)
        pairBox.client?.onSendToServer?(framed)
        try await waitUntil { pairBox.host?.isClosed == true }
    }

    @Test("Invalid authProof signature is rejected and legacy unpinned clients still work")
    @MainActor
    func invalidProofAndLegacyFallback() async throws {
        let suite = "fun.yunle.pad.security.legacy.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let server = PadLANServer(
            executor: HardeningExecutor(),
            defaults: defaults,
            hostNameProvider: { "Mac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        // Invalid signature during authProof
        let badTransport = PairedHostTransport()
        let badSessionID = UUID()
        server.registerSession(id: badSessionID, transport: badTransport)
        let idKey = ControlIdentity().publicKey
        let eph = ControlHandshake()
        server.handleIncomingCommand(
            .hello(
                clientID: "bad-sig-client",
                clientName: "Bad",
                protocolVersion: PadServiceConstants.protocolVersion,
                motionV1: false,
                identityPublicKey: idKey,
                ephemeralPublicKey: eph.publicKey
            ),
            from: badSessionID
        )
        // Extract server challenge ack to build the channel, then send a garbage signature.
        let ackFrame = try #require(badTransport.sentRawFrames.first)
        var buf = PadFrameBuffer()
        let cmds = try buf.append(ackFrame)
        guard case let .helloAck(_, .challengeRequired, _, _, _, serverEph?, challenge?, _) = cmds.first else {
            Issue.record("Expected challengeRequired ack")
            return
        }
        var clientChannel = try eph.deriveChannel(peerEphemeralPublicKey: serverEph, challenge: challenge, isServer: false)
        let badProofFrame = try clientChannel.sealFrame(.authProof(signature: Data(repeating: 0x01, count: 64)))
        server.receiveData(badProofFrame, from: badSessionID)
        try await waitUntil { badTransport.isClosed }
        #expect(server.pendingDevice == nil)

        // Legacy unpinned client still works cleanly
        let legacyTransport = PairedHostTransport()
        let legacyID = UUID()
        server.registerSession(id: legacyID, transport: legacyTransport)
        server.handleIncomingCommand(
            .hello(clientID: "legacy-client-1", clientName: "Legacy", protocolVersion: PadServiceConstants.protocolVersion),
            from: legacyID
        )
        #expect(server.pendingDevice?.clientID == "legacy-client-1")
        server.approvePendingDevice()
        #expect(server.connectedClientID == "legacy-client-1")
        #expect(!server.isControlChannelEncrypted)
    }
}

@Suite("P0/P1/P2 Regression Fixes")
struct HardeningRegressionTests {
    @Test("H.264 parameter set classifier orders SPS/PPS by NAL unit type")
    func h264ParameterSetClassification() {
        let sps1 = Data([0x67, 0x42, 0x00, 0x1F]) // NAL type 7
        let sps2 = Data([0x27, 0x64, 0x00, 0x28]) // NAL type 7
        let pps1 = Data([0x68, 0xCE, 0x3C, 0x80]) // NAL type 8
        let idr = Data([0x65, 0x88, 0x84])        // NAL type 5 (ignored)

        let reversed = LiveViewH264Encoder.classifyParameterSets([pps1, idr, sps1])
        #expect(reversed?.sps == [sps1])
        #expect(reversed?.pps == [pps1])

        let multiple = LiveViewH264Encoder.classifyParameterSets([sps1, pps1, sps2])
        #expect(multiple?.sps == [sps1, sps2])
        #expect(multiple?.pps == [pps1])

        #expect(LiveViewH264Encoder.classifyParameterSets([sps1]) == nil)
        #expect(LiveViewH264Encoder.classifyParameterSets([pps1]) == nil)
        #expect(LiveViewH264Encoder.classifyParameterSets([]) == nil)
    }

    @Test("Live View held left button auto-releases after lease expiry and extends on leftDrag")
    @MainActor
    func liveViewHeldButtonLease() async throws {
        let suite = "fun.yunle.pad.liveview.lease.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = HardeningExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "Mac" },
            observeWorkspace: false,
            commandScheduler: { $0() },
            liveViewProvider: FakeLeaseLiveViewProvider()
        )
        server.heldButtonLeaseDuration = .milliseconds(80)

        let transport = PairedHostTransport()
        let sessionID = UUID()
        server.registerSession(id: sessionID, transport: transport)
        server.handleIncomingCommand(
            .hello(clientID: "lv-lease-client", clientName: "iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: sessionID
        )
        server.approvePendingDevice()

        server.handleIncomingCommand(
            .liveViewStart(requestID: "req-1", config: PadLiveViewConfig(), requestPermissionPrompt: false),
            from: sessionID
        )
        try await waitUntil { server.isLiveViewActive }
        let streamID = try #require(transport.sentRawFrames.compactMap { data -> String? in
            var buf = PadFrameBuffer()
            guard let cmds = try? buf.append(data) else { return nil }
            for cmd in cmds {
                if case let .liveViewOffer(_, sid, _, _, _) = cmd { return sid }
            }
            return nil
        }.first)

        // leftDown starts lease; leftDrag at 40ms extends it past 80ms.
        server.handleIncomingCommand(
            .liveViewPointer(streamID: streamID, point: PadNormalizedPoint(x: 0.5, y: 0.5), action: .leftDown),
            from: sessionID
        )
        try await Task.sleep(for: .milliseconds(45))
        #expect(executor.releaseCount == 0)
        server.handleIncomingCommand(
            .liveViewPointer(streamID: streamID, point: PadNormalizedPoint(x: 0.6, y: 0.5), action: .leftDrag),
            from: sessionID
        )
        try await Task.sleep(for: .milliseconds(50))
        #expect(executor.releaseCount == 0)

        // After lease expires without further drags or leftUp, releaseTransientInputState fires.
        try await waitUntil({ executor.releaseCount == 1 }, timeoutMs: 500)
        server.stop()
    }

    @Test("Stale paste-file temporary directories are cleaned while fresh ones are preserved")
    func tempFileRelayCleanup() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("yunpad-cleanup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let staleDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let freshDir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)

        let now = Date()
        let oldDate = now.addingTimeInterval(-7200)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleDir.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: freshDir.path)

        MacCGEventInjector.cleanupStaleTemporaryFiles(in: root, olderThan: 3600, now: now)
        #expect(!FileManager.default.fileExists(atPath: staleDir.path))
        #expect(FileManager.default.fileExists(atPath: freshDir.path))
    }

    @Test("Clipboard snapshot skips empty metadata markers and enforces byte cap")
    @MainActor
    func clipboardSnapshotHardening() {
        #expect(SystemPadPasteboardAccess.isSkippableEmptyMetadataType("org.nspasteboard.TransientType"))
        #expect(SystemPadPasteboardAccess.isSkippableEmptyMetadataType("org.nspasteboard.AutoGeneratedType"))
        #expect(SystemPadPasteboardAccess.isSkippableEmptyMetadataType("CorePasteboardFlavorType 0x54455854"))
        #expect(!SystemPadPasteboardAccess.isSkippableEmptyMetadataType("org.nspasteboard.ConcealedType"))
        #expect(!SystemPadPasteboardAccess.isSkippableEmptyMetadataType("public.utf8-plain-text"))

        let name = NSPasteboard.Name("fun.yunle.pad.cap.test.\(UUID().uuidString)")
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }
        board.clearContents()
        let payload = String(repeating: "A", count: 128)
        #expect(board.setString(payload, forType: .string))

        let smallCap = SystemPadPasteboardAccess(
            pasteboard: board,
            restoreOps: DummyRestoreOps(pasteboard: board),
            maxSnapshotTotalBytes: 64
        )
        #expect(smallCap.captureSnapshot() == nil)

        let adequateCap = SystemPadPasteboardAccess(
            pasteboard: board,
            restoreOps: DummyRestoreOps(pasteboard: board),
            maxSnapshotTotalBytes: 1024
        )
        #expect(adequateCap.captureSnapshot()?.count == 1)
    }

    @Test("Stale pairing approval or rejection ID does not act on a superseded request")
    @MainActor
    func stalePairingIDIgnored() {
        let suite = "fun.yunle.pad.pairing.stale.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let server = PadLANServer(
            executor: HardeningExecutor(),
            defaults: defaults,
            hostNameProvider: { "Mac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        let firstID = UUID()
        let firstTransport = PairedHostTransport()
        server.registerSession(id: firstID, transport: firstTransport)
        server.handleIncomingCommand(
            .hello(clientID: "device-first-id", clientName: "First", protocolVersion: PadServiceConstants.protocolVersion),
            from: firstID
        )
        #expect(server.pendingDevice?.id == firstID)

        let secondID = UUID()
        let secondTransport = PairedHostTransport()
        server.registerSession(id: secondID, transport: secondTransport)
        server.handleIncomingCommand(
            .hello(clientID: "device-second-id", clientName: "Second", protocolVersion: PadServiceConstants.protocolVersion),
            from: secondID
        )
        #expect(server.pendingDevice?.id == secondID)
        #expect(firstTransport.isClosed)

        server.approvePendingDevice(id: firstID)
        #expect(server.connectedClientID == nil)
        #expect(server.pendingDevice?.id == secondID)

        server.rejectPendingDevice(id: firstID)
        #expect(server.pendingDevice?.id == secondID)
        #expect(!secondTransport.isClosed)

        server.approvePendingDevice(id: secondID)
        #expect(server.connectedClientID == "device-second-id")
        #expect(server.pendingDevice == nil)
    }
}

@MainActor
private final class DummyRestoreOps: PadPasteboardRestoreOperations {
    private let pasteboard: NSPasteboard
    init(pasteboard: NSPasteboard) { self.pasteboard = pasteboard }
    var changeCount: Int { pasteboard.changeCount }
    func prepareItems(from snapshot: [PadPasteboardItemSnapshot]) -> [NSPasteboardItem]? { nil }
    func clearContents() -> Int { pasteboard.clearContents() }
    func writeItems(_ items: [NSPasteboardItem]) -> Bool { false }
}
#endif
