#if os(macOS)
import AppKit
import Network
import PadMotionTransport
import PadReminderTransport
import PadLiveViewTransport
@testable import PadClientCore
import CoreGraphics
import Foundation
import Testing
@testable import PadHostCore
@testable import PadProtocol

@Test func applicationActivationRecoversOnlyMissingOrFullyMinimizedWindows() {
    func recovery(_ states: [Bool?]?) -> MacCGEventInjector.WindowRecovery {
        .init(windows: states) { $0 }
    }
    #expect(recovery([]) == .reopen)
    #expect(recovery([true, true]) == .restoreFirst)
    #expect(recovery([true, false]) == .none)
    #expect(recovery([false]) == .none)
    #expect(recovery([true, nil]) == .none)
    #expect(recovery(nil) == .none)
}

@Test func identifiesOnlyCodexComposerEditors() {
    #expect(CodexComposer.isComposer(classes: ["ProseMirror"], parentClasses: ["ComposerLayoutBody-abc"]))
    #expect(!CodexComposer.isComposer(classes: ["ProseMirror"], parentClasses: ["comment"]))
    #expect(!CodexComposer.isComposer(classes: ["search"], parentClasses: ["ComposerLayoutBody-abc"]))
}

@Test func codexArchiveRoutesTheEntireChordToOneProcess() throws {
    let command = PadCommand.keyTap(keyCode: .a, modifiers: [.command, .shift], emitModifierFlagsChanged: true)
    for active in [true, false] {
        let global = LockedCounter()
        let targeted = LockedCounter()
        let resolutions = LockedCounter()
        let injector = MacCGEventInjector(
            accessibilityProvider: { true },
            eventBuilder: { _ in CGEvent(source: nil) },
            eventPoster: { _ in _ = global.next() },
            activeCodexPoster: {
                _ = resolutions.next()
                guard active else { return nil }
                return { _ in _ = targeted.next() }
            }
        )
        #expect(injector.execute(command).ok)
        #expect(resolutions.value == 1)
        #expect(global.value == (active ? 0 : 6))
        #expect(targeted.value == (active ? 6 : 0))
        #expect(injector.keyTap(keyCode: .a, modifiers: .command, emitModifierFlagsChanged: true))
        #expect(resolutions.value == 1)
        #expect(global.value == (active ? 4 : 10))
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0

    var value: Int {
        lock.withLock { _value }
    }

    func next() -> Int {
        lock.withLock {
            let current = _value
            _value += 1
            return current
        }
    }
}

@MainActor
private final class FakePasteboardAccess: PadPasteboardAccess {
    var changeCount: Int = 10
    var snapshotToReturn: [PadPasteboardItemSnapshot]? = [
        PadPasteboardItemSnapshot(entries: [
            PadPasteboardEntry(type: "public.utf8-plain-text", data: Data("original".utf8)),
            PadPasteboardEntry(type: "public.html", data: Data("<b>original</b>".utf8)),
        ]),
    ]
    var setStringResult = true
    var restoreOutcome: PadPasteboardRestoreOutcome = .restored
    var clearCalls = 0
    var writtenImage: Data?
    var writtenFile: URL?
    func setFileURL(_ url: URL) -> Bool { writtenFile = url; return true }
    func setPNG(_ data: Data) -> Bool { writtenImage = data; return true }
    var writtenStrings: [String] = []
    var restoreCalls: [(snapshot: [PadPasteboardItemSnapshot], expectedChangeCount: Int)] = []
    var onCapture: (() -> Void)?
    var onSetString: (() -> Void)?
    var onBeforeRestoreCheck: ((Int) -> Void)?

    func captureSnapshot() -> [PadPasteboardItemSnapshot]? {
        onCapture?()
        return snapshotToReturn
    }

    func clearContents() -> Int {
        clearCalls += 1
        changeCount += 1
        return changeCount
    }

    func setString(_ string: String) -> Bool {
        writtenStrings.append(string)
        onSetString?()
        return setStringResult
    }

    func restoreSnapshot(
        _ snapshot: [PadPasteboardItemSnapshot],
        expectedChangeCount: Int
    ) -> PadPasteboardRestoreOutcome {
        onBeforeRestoreCheck?(expectedChangeCount)
        restoreCalls.append((snapshot, expectedChangeCount))
        if restoreOutcome != .restored {
            return restoreOutcome
        }
        guard changeCount == expectedChangeCount else {
            return .skippedOwnershipChanged
        }
        changeCount += 1
        return .restored
    }
}

private final class FakeHostTransport: PadHostSessionTransport, @unchecked Sendable {
    var linkInfo: PadLinkInfo?
    private let lock = NSLock()
    private var _sentCommands: [PadCommand] = []
    private var _closed = false

    init(linkInfo: PadLinkInfo? = nil) {
        self.linkInfo = linkInfo
    }

    var sentCommands: [PadCommand] {
        lock.withLock { _sentCommands }
    }

    var lastVoiceInput: PadVoiceInput? {
        for command in sentCommands.reversed() {
            if case let .hostState(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, input) = command {
                return input
            }
        }
        return nil
    }

    var isClosed: Bool {
        lock.withLock { _closed }
    }

    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void) {
        var buffer = PadFrameBuffer()
        if let commands = try? buffer.append(data) {
            lock.withLock { _sentCommands.append(contentsOf: commands) }
        }
        completion(nil)
    }

    func close() {
        lock.withLock { _closed = true }
    }
}

private final class RecordingExecutor: PadCommandExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [PadCommand] = []
    private var _voiceShortcuts: [MacVoiceShortcut] = []

    var voiceShortcuts: [MacVoiceShortcut] { lock.withLock { _voiceShortcuts } }

    func executeVoiceShortcut(_ shortcut: MacVoiceShortcut) -> PadCommandExecutionResult {
        lock.withLock {
            _voiceShortcuts.append(shortcut)
            return _nextResult
        }
    }
    private var _nextResult = PadCommandExecutionResult(ok: true)
    private var _releaseCount = 0

    var commands: [PadCommand] {
        lock.withLock { _commands }
    }

    var releaseCount: Int {
        lock.withLock { _releaseCount }
    }

    func setNextResult(_ result: PadCommandExecutionResult) {
        lock.withLock { _nextResult = result }
    }

    func execute(_ command: PadCommand) -> PadCommandExecutionResult {
        lock.withLock {
            _commands.append(command)
            return _nextResult
        }
    }

    func releaseTransientInputState() {
        lock.withLock { _releaseCount += 1 }
    }
}

private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suite = "fun.yunle.pad.tests.\(UUID().uuidString)"
    let defaults = makeInMemoryTestDefaults(suite: suite)
    cleanupTestDefaults(defaults, suite: suite)
    return (defaults, suite)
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

@MainActor
private final class FakeRestoreOperations: PadPasteboardRestoreOperations {
    var changeCount: Int = 20
    var preparedItemsResult: [NSPasteboardItem]? = [NSPasteboardItem()]
    var clearCalls = 0
    var writeCalls = 0
    var writeResult = true
    var mutateAfterClear = false

    func prepareItems(from snapshot: [PadPasteboardItemSnapshot]) -> [NSPasteboardItem]? {
        preparedItemsResult
    }

    func clearContents() -> Int {
        clearCalls += 1
        changeCount += 1
        let returned = changeCount
        if mutateAfterClear {
            changeCount += 1
        }
        return returned
    }

    func writeItems(_ items: [NSPasteboardItem]) -> Bool {
        writeCalls += 1
        return writeResult
    }
}

@Suite("PadHostCore Injector", .serialized)
struct PadHostInjectorTests {
    @Test("File relay preserves the name and bytes and rejects paths or changed targets")
    @MainActor
    func pasteFile() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.setString("original", forType: .string))
        let access = SystemPadPasteboardAccess(pasteboard: board)
        let boardName = board.name
        nonisolated(unsafe) var received: URL?
        let injector = MacCGEventInjector(frontmostID: { "app" }, pasteboardFactory: { access },
                                         accessibilityProvider: { true }, pasteAction: { key in
            #expect(!key)
            MainActor.assumeIsolated {
                received = (NSPasteboard(name: boardName).readObjects(forClasses: [NSURL.self]) as? [URL])?.first
            }
            return .init(ok: true)
        })
        let bytes = Data("%PDF-1.7".utf8)
        func command(_ name: String, _ target: String) -> PadCommand {
            .pasteFile(requestID: "test", chunk: .init(transferID: UUID(), name: name, target: target,
                       total: bytes.count, offset: 0, data: bytes))
        }
        #expect(!injector.execute(command("../bad.pdf", "app")).ok)
        #expect(!injector.execute(command("bad.pdf", "other")).ok)
        #expect(received == nil)
        #expect(injector.execute(command("中文 文件.pdf", "app")).ok)
        let url = try #require(received)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(url.lastPathComponent == "中文 文件.pdf")
        #expect(try Data(contentsOf: url) == bytes)
        #expect(board.string(forType: .string) == "original")
    }

    @Test("Image relay validates, pastes PNG without Return, and restores the original pasteboard")
    @MainActor
    func pasteImage() throws {
        let pb = FakePasteboardAccess()
        nonisolated(unsafe) var calls: [Bool] = []
        let injector = MacCGEventInjector(frontmostID: { "app" }, pasteboardFactory: { pb },
                                         accessibilityProvider: { true }, pasteAction: { key in
            calls.append(key)
            return .init(ok: true)
        })
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for type in [NSBitmapImageRep.FileType.png, .jpeg] {
            let raw = try #require(bitmap.representation(using: type, properties: [:]))
            let data = try #require(PadImageEncoder.prepare(raw))
            let command = PadCommand.pasteImage(requestID: "img", data: data, targetBundleID: "app")
            let frame = try PadFrameCodec.encode(command)
            let decoded = try PadFrameCodec.decodePayload(Data(frame.dropFirst(4)))
            #expect(decoded == command)
            #expect(injector.execute(decoded).ok)
            let output = try #require(pb.writtenImage)
            #expect(output.starts(with: [137, 80, 78, 71]))
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents()
            #expect(board.setString("before", forType: .string))
            let access = SystemPadPasteboardAccess(pasteboard: board)
            let snapshot = try #require(access.captureSnapshot())
            let count = access.clearContents()
            #expect(access.setPNG(output))
            #expect(board.changeCount == count)
            #expect(board.data(forType: .png) == output)
            #expect(access.restoreSnapshot(snapshot, expectedChangeCount: count) == .restored)
            #expect(board.string(forType: .string) == "before")
            #expect(NSBitmapImageRep(data: output)?.pixelsWide == 40)
            #expect(!injector.execute(.pasteImage(requestID: "wrong", data: data, targetBundleID: "other")).ok)
        }
        #expect(!injector.execute(.pasteImage(requestID: "invalid", data: Data([1]), targetBundleID: "app")).ok)
        #expect(calls == [false, false])
        #expect(pb.clearCalls == 2)
        #expect(pb.restoreCalls.count == 2)
        #expect(pb.restoreCalls.first?.snapshot == pb.snapshotToReturn)
        #expect(pb.writtenStrings.isEmpty)
    }

    @Test("Captures multi-type snapshot, pastes, and restores cleanly")
    @MainActor
    func normalPasteAndRestore() {
        let pb = FakePasteboardAccess()
        let expectedSnapshot = pb.snapshotToReturn!
        nonisolated(unsafe) var pasteCalls: [Bool] = []
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { pressReturn in
                pasteCalls.append(pressReturn)
                return PadCommandExecutionResult(ok: true)
            }
        )

        let result = injector.execute(.pasteText(requestID: "r1", text: "你好", pressReturnAfter: true))
        #expect(result == PadCommandExecutionResult(ok: true, message: nil, restoredClipboard: true))
        #expect(pb.writtenStrings == ["你好"])
        #expect(pasteCalls == [true])
        #expect(pb.restoreCalls.count == 1)
        #expect(pb.restoreCalls[0].snapshot == expectedSnapshot)
        #expect(pb.restoreCalls[0].expectedChangeCount == 11)
    }

    @Test("Aborts before clearing clipboard when snapshot contains unreadable items")
    @MainActor
    func abortsOnUnreadableClipboard() {
        let pb = FakePasteboardAccess()
        pb.snapshotToReturn = nil
        nonisolated(unsafe) var pasteCalled = false
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in
                pasteCalled = true
                return PadCommandExecutionResult(ok: true)
            }
        )

        let result = injector.execute(.pasteText(requestID: "r2", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(result.message != nil)
        #expect(pb.clearCalls == 0)
        #expect(!pasteCalled)
    }

    @Test("Aborts before touching clipboard when Accessibility permission is missing")
    @MainActor
    func abortsWithoutAccessibility() {
        let pb = FakePasteboardAccess()
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { false },
            pasteAction: { _ in PadCommandExecutionResult(ok: true) }
        )

        let result = injector.execute(.pasteText(requestID: "r3", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(pb.clearCalls == 0)
    }

    @Test("Aborts before pasting when clipboard changes during successful setString")
    @MainActor
    func abortsOnOwnershipChangeDuringSuccessfulSetString() {
        let pb = FakePasteboardAccess()
        pb.onSetString = { pb.changeCount += 1 }
        nonisolated(unsafe) var pasteCalled = false
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in
                pasteCalled = true
                return PadCommandExecutionResult(ok: true)
            }
        )

        let result = injector.execute(.pasteText(requestID: "r3b", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(!result.restoredClipboard)
        #expect(!pasteCalled)
        #expect(pb.restoreCalls.isEmpty)
    }

    @Test("Skips restore and returns explicit warning when another app modifies clipboard during paste")
    @MainActor
    func skipsRestoreOnInterveningChange() {
        let pb = FakePasteboardAccess()
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in
                MainActor.assumeIsolated { pb.changeCount += 1 }
                return PadCommandExecutionResult(ok: true)
            }
        )

        let result = injector.execute(.pasteText(requestID: "r4", text: "hi", pressReturnAfter: false))
        #expect(result.ok)
        #expect(!result.restoredClipboard)
        #expect(result.message?.contains("已跳过回滚") == true)
    }

    @Test("Skips restore on setString failure if clipboard ownership changed")
    @MainActor
    func setStringFailureRespectsOwnership() {
        let pb = FakePasteboardAccess()
        pb.setStringResult = false
        pb.onSetString = { pb.changeCount += 1 }
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in PadCommandExecutionResult(ok: true) }
        )

        let result = injector.execute(.pasteText(requestID: "r5", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(!result.restoredClipboard)
        #expect(result.message?.contains("已跳过回滚") == true)
    }

    @Test("Restores snapshot on setString failure when ownership is unchanged")
    @MainActor
    func setStringFailureRestoresWhenOwned() {
        let pb = FakePasteboardAccess()
        let expected = pb.snapshotToReturn!
        pb.setStringResult = false
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in PadCommandExecutionResult(ok: true) }
        )

        let result = injector.execute(.pasteText(requestID: "r6", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(result.restoredClipboard)
        #expect(pb.restoreCalls.count == 1)
        #expect(pb.restoreCalls[0].snapshot == expected)
    }

    @Test("Propagates negative ACK when paste event injection fails while still restoring clipboard")
    @MainActor
    func propagatesPasteInjectionFailure() {
        let pb = FakePasteboardAccess()
        let expected = pb.snapshotToReturn!
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in PadCommandExecutionResult(ok: false, message: "Mac 键盘事件创建失败") }
        )

        let result = injector.execute(.pasteText(requestID: "r6b", text: "hi", pressReturnAfter: false))
        #expect(!result.ok)
        #expect(result.restoredClipboard)
        #expect(result.message == "Mac 键盘事件创建失败")
        #expect(pb.restoreCalls.count == 1)
        #expect(pb.restoreCalls[0].snapshot == expected)
    }

    @Test("Pre-builds full CGEvent sequence and aborts without posting or touching clipboard on any creation failure")
    @MainActor
    func preflightCGEventFailuresAbortCleanly() {
        let cases: [(name: String, failAtIndex: Int, pressReturnAfter: Bool)] = [
            ("modifier-down", 0, true),
            ("cmd-v-key-down", 1, true),
            ("cmd-v-key-up", 2, true),
            ("modifier-release", 3, true),
            ("optional-return-down", 4, true),
            ("optional-return-up", 5, true),
        ]

        for testCase in cases {
            let pb = FakePasteboardAccess()
            let buildIndex = LockedCounter()
            let postedCount = LockedCounter()
            let injector = MacCGEventInjector(
                pasteboardFactory: { pb },
                accessibilityProvider: { true },
                eventBuilder: { spec in
                    let idx = buildIndex.next()
                    if idx == testCase.failAtIndex {
                        return nil
                    }
                    return CGEvent(
                        keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                        virtualKey: 0,
                        keyDown: true
                    )
                },
                eventPoster: { _ in _ = postedCount.next() }
            )

            let result = injector.execute(
                .pasteText(requestID: "preflight-\(testCase.name)", text: "hello", pressReturnAfter: testCase.pressReturnAfter)
            )
            #expect(!result.ok, "Expected failure for \(testCase.name)")
            #expect(postedCount.value == 0, "No events should be posted when \(testCase.name) fails")
            #expect(pb.clearCalls == 0, "Clipboard should stay untouched when \(testCase.name) fails")
        }
    }

    @Test("Combines execution failure and clipboard ownership loss warnings instead of dropping either")
    @MainActor
    func combinesExecutionAndRestoreWarnings() {
        let pb = FakePasteboardAccess()
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in
                MainActor.assumeIsolated { pb.changeCount += 1 }
                return PadCommandExecutionResult(ok: false, message: "自动回车失败")
            }
        )

        let result = injector.execute(.pasteText(requestID: "r6c", text: "hi", pressReturnAfter: true))
        #expect(!result.ok)
        #expect(!result.restoredClipboard)
        #expect(result.message?.contains("自动回车失败") == true)
        #expect(result.message?.contains("已跳过回滚") == true)
    }

    @Test("SystemPadPasteboardAccess handles preparation failure before clear and ownership change between clear and write")
    @MainActor
    func systemRestoreIntermediateFailures() {
        let name = NSPasteboard.Name("fun.yunle.pad.test.ops.\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: name)
        defer { pasteboard.releaseGlobally() }

        let snapshot = [
            PadPasteboardItemSnapshot(entries: [
                PadPasteboardEntry(type: "public.utf8-plain-text", data: Data("orig".utf8)),
            ]),
        ]

        // 1. Preparation failure must NOT clear clipboard.
        let prepOps = FakeRestoreOperations()
        prepOps.preparedItemsResult = nil
        let prepAccess = SystemPadPasteboardAccess(pasteboard: pasteboard, restoreOps: prepOps)
        #expect(prepAccess.restoreSnapshot(snapshot, expectedChangeCount: prepOps.changeCount) == .failedPreparation)
        #expect(prepOps.clearCalls == 0)
        #expect(prepOps.writeCalls == 0)

        // 2. Ownership change between clearContents and writeItems must abort before writeItems.
        let raceOps = FakeRestoreOperations()
        raceOps.mutateAfterClear = true
        let raceAccess = SystemPadPasteboardAccess(pasteboard: pasteboard, restoreOps: raceOps)
        #expect(raceAccess.restoreSnapshot(snapshot, expectedChangeCount: raceOps.changeCount) == .skippedOwnershipChanged)
        #expect(raceOps.clearCalls == 1)
        #expect(raceOps.writeCalls == 0)
    }

    @Test("Propagates warning when clipboard restore fails after paste")
    @MainActor
    func propagatesRestoreFailureWarning() {
        let pb = FakePasteboardAccess()
        pb.restoreOutcome = .failedWrite
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in PadCommandExecutionResult(ok: true) }
        )

        let result = injector.execute(.pasteText(requestID: "r7", text: "hi", pressReturnAfter: false))
        #expect(result.ok)
        #expect(!result.restoredClipboard)
        #expect(result.message?.contains("恢复原剪贴板失败") == true)
    }

    @Test("SystemPadPasteboardAccess validates items before clearing and checks ownership")
    @MainActor
    func systemRestoreOwnershipCheck() {
        // Use a dedicated pasteboard name so the real user clipboard is never touched.
        let name = NSPasteboard.Name("fun.yunle.pad.test.\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: name)
        defer { pasteboard.releaseGlobally() }

        let initialCount = pasteboard.clearContents()
        #expect(pasteboard.setString("keep-me", forType: .string))
        let access = SystemPadPasteboardAccess(pasteboard: pasteboard)

        let snapshot = [
            PadPasteboardItemSnapshot(entries: [
                PadPasteboardEntry(type: "public.utf8-plain-text", data: Data("old".utf8)),
            ]),
        ]
        // Stale expectedChangeCount must leave clipboard intact.
        let skipped = access.restoreSnapshot(snapshot, expectedChangeCount: initialCount - 1)
        #expect(skipped == .skippedOwnershipChanged)
        #expect(pasteboard.string(forType: .string) == "keep-me")

        // Matching expectedChangeCount restores cleanly.
        let restored = access.restoreSnapshot(snapshot, expectedChangeCount: initialCount)
        #expect(restored == .restored)
        #expect(pasteboard.string(forType: .string) == "old")
    }

    @Test("Consecutive pastes do not contaminate each other")
    @MainActor
    func consecutivePastes() {
        let pb = FakePasteboardAccess()
        let expected = pb.snapshotToReturn!
        let injector = MacCGEventInjector(
            pasteboardFactory: { pb },
            accessibilityProvider: { true },
            pasteAction: { _ in PadCommandExecutionResult(ok: true) }
        )

        let first = injector.execute(.pasteText(requestID: "r8a", text: "first", pressReturnAfter: false))
        let second = injector.execute(.pasteText(requestID: "r8b", text: "second", pressReturnAfter: true))
        #expect(first.ok && first.restoredClipboard)
        #expect(second.ok && second.restoredClipboard)
        #expect(pb.writtenStrings == ["first", "second"])
        #expect(pb.restoreCalls.map(\.snapshot) == [expected, expected])
    }
}

@Suite("PadHostCore Server Trust")
struct PadHostServerTrustTests {
    @Test @MainActor
    func voiceResolvesAtTriggerAfterAuthorizationAndPreservesOtherCommands() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let executor = RecordingExecutor()
        let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "Mac" },
                                  observeWorkspace: false, commandScheduler: { $0() })
        defer { server.stop() }
        let first = try #require(MacVoiceShortcut(keyCodes: [61]))
        let second = try #require(MacVoiceShortcut(keyCodes: [59, 58, 9]))
        var detected: MacVoiceShortcut? = first
        server.readVoiceShortcut = { method in
            #expect(method == .doubao)
            guard let detected else { throw VoiceShortcutReader.Failure.disabled }
            return detected
        }
        server.configureVoice(.doubao)
        let transport = FakeHostTransport()
        let session = UUID()
        server.registerSession(id: session, transport: transport)
        server.handleIncomingCommand(.hello(clientID: "phone-123", clientName: "Phone",
            protocolVersion: PadServiceConstants.protocolVersion), from: session)
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts.isEmpty)
        server.approvePendingDevice()
        server.triggerLocal(.voiceTrigger)
        detected = second
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts == [first, second])
        #expect(transport.lastVoiceInput?.name == "豆包输入法")
        #expect(transport.lastVoiceInput?.shortcut == second.label)

        let modified = PadCommand.keyTap(keyCode: .f6, modifiers: .control, emitModifierFlagsChanged: true)
        server.handleIncomingCommand(modified, from: session)
        #expect(executor.commands == [modified])

        detected = nil
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts == [first, second])
        #expect(server.voice.issue != nil)
        #expect(!server.voice.supportsPhoneMicrophone)
        server.configureVoice(.doubao, manual: first)
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts == [first, second, first])

        executor.setNextResult(.init(ok: false, message: "Unable to post keyboard events"))
        server.handleIncomingCommand(.voiceTrigger, from: session)
        try await requireEventually {
            transport.sentCommands.contains(.smartActionFailed(message: "Unable to post keyboard events"))
        }
    }

    @Test @MainActor
    func voiceMetadataFollowsSelectionAndReconnect() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                                  hostNameProvider: { "Mac" }, observeWorkspace: false)
        defer { server.stop() }
        let rightOption = try #require(MacVoiceShortcut(keyCodes: [61]))
        let firstIcon = Data([1, 2]), secondIcon = Data([3, 4])
        server.appIconCache[try #require(MacVoiceInputMethod.doubao.bundleIdentifier)] = firstIcon
        server.appIconCache[try #require(MacVoiceInputMethod.weType.bundleIdentifier)] = secondIcon
        var detected: MacVoiceShortcut?
        server.readVoiceShortcut = { _ in
            guard let detected else { throw VoiceShortcutReader.Failure.unavailable }
            return detected
        }
        server.selectVoiceInputMethod(.doubao)
        let hello = PadCommand.hello(clientID: "voice-phone", clientName: "Phone",
                                     protocolVersion: PadServiceConstants.protocolVersion)
        let first = FakeHostTransport(), firstID = UUID()
        server.registerSession(id: firstID, transport: first)
        server.handleIncomingCommand(hello, from: firstID)
        #expect(first.lastVoiceInput == nil)
        detected = rightOption
        server.approvePendingDevice()
        #expect(first.lastVoiceInput == PadVoiceInput(name: "豆包输入法", shortcut: "右⌥", iconPNG: firstIcon))

        server.configureVoice(.weType, manual: .f6)
        #expect(first.lastVoiceInput == PadVoiceInput(name: "微信输入法", shortcut: "F6", iconPNG: secondIcon))
        server.configureVoice(.other, manual: .f6)
        #expect(first.lastVoiceInput == PadVoiceInput(name: "其他听写工具", shortcut: "F6"))
        server.selectVoiceInputMethod(.doubao)
        server.sessionDidClose(firstID)
        detected = .f6
        let next = FakeHostTransport(), nextID = UUID()
        server.registerSession(id: nextID, transport: next)
        server.handleIncomingCommand(hello, from: nextID)
        #expect(next.lastVoiceInput == PadVoiceInput(name: "豆包输入法", shortcut: "F6", iconPNG: firstIcon))
        #expect(first.lastVoiceInput?.shortcut == "右⌥")
    }

    @Test @MainActor
    func followingSystemPublishesToolIconAndShortcutTogether() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let executor = RecordingExecutor()
        let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "Mac" },
                                  observeWorkspace: false, commandScheduler: { $0() })
        defer { server.stop() }
        let option = try #require(MacVoiceShortcut(keyCodes: [61]))
        let custom = try #require(MacVoiceShortcut(keyCodes: [62, 9], tapCount: 2))
        server.currentInputMethod = { .doubao }
        server.readVoiceShortcut = { method in
            #expect(method == .doubao)
            return option
        }
        server.appIconCache[try #require(MacVoiceInputMethod.doubao.bundleIdentifier)] = Data([1])
        server.appIconCache[try #require(MacVoiceInputMethod.weType.bundleIdentifier)] = Data([2])
        server.configureVoice(.weType, manual: custom)
        server.configureVoice(.other, manual: .f6)
        let transport = FakeHostTransport(), session = UUID()
        server.registerSession(id: session, transport: transport)
        server.handleIncomingCommand(.hello(clientID: "follow-phone", clientName: "Phone",
            protocolVersion: PadServiceConstants.protocolVersion), from: session)
        server.approvePendingDevice()
        server.systemInputDidChange()
        #expect(server.voice.method == .other)
        server.setFollowsSystemInput(true)
        #expect(defaults.bool(forKey: MacVoiceConfiguration.followKey))
        #expect(transport.lastVoiceInput == PadVoiceInput(name: "豆包输入法", shortcut: "右⌥", iconPNG: Data([1])))
        server.currentInputMethod = { .weType }
        server.systemInputDidChange()
        #expect(transport.lastVoiceInput == PadVoiceInput(name: "微信输入法", shortcut: custom.label, iconPNG: Data([2])))
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts == [custom])
        server.currentInputMethod = { nil }
        server.systemInputDidChange()
        #expect(transport.lastVoiceInput == PadVoiceInput(name: "其他听写工具", shortcut: "F6"))
        // Recover from a missed notification before injecting the next key.
        server.currentInputMethod = { .doubao }
        server.handleIncomingCommand(.voiceTrigger, from: session)
        #expect(executor.voiceShortcuts == [custom, option])
        server.setFollowsSystemInput(false)
        #expect(server.voice.method == .other)
        #expect(!defaults.bool(forKey: MacVoiceConfiguration.followKey))
        server.setFollowsSystemInput(true)
        server.selectVoiceInputMethod(.weType)
        server.systemInputDidChange()
        #expect(!server.followsSystemInput)
        #expect(server.voice.shortcut == custom)
    }

    @Test @MainActor
    func editingFollowedShortcutPreservesPinAndRejectsStaleEditor() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                                  hostNameProvider: { "Mac" }, observeWorkspace: false)
        defer { server.stop() }
        let option = try #require(MacVoiceShortcut(keyCodes: [61]))
        let custom = try #require(MacVoiceShortcut(keyCodes: [62], tapCount: 2))
        server.configureVoice(.other, manual: .f6)
        server.readVoiceShortcut = { _ in option }
        server.currentInputMethod = { .doubao }
        server.setFollowsSystemInput(true)
        server.updateVoiceShortcut(custom, for: .doubao)
        #expect(server.followsSystemInput && server.voice.shortcut == custom)
        #expect(MacVoiceConfiguration.load(from: defaults).method == .other)
        server.currentInputMethod = { .weType }
        server.updateVoiceShortcut(.f6, for: .doubao)
        #expect(server.voice.method == .weType && server.voice.automatic)
        server.currentInputMethod = { .doubao }
        server.systemInputDidChange()
        #expect(server.voice.shortcut == custom)
        server.updateVoiceShortcut(nil, for: .doubao)
        #expect(server.voice.automatic && server.voice.shortcut == option)
        server.currentInputMethod = { nil }
        server.systemInputDidChange()
        #expect(server.voice.method == .other && server.voice.shortcut == .f6)
    }

    @Test @MainActor
    func followingSystemDefersChangesDuringMacDictation() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let executor = RecordingExecutor()
        let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "Mac" },
                                  observeWorkspace: false, commandScheduler: { $0() })
        defer { server.stop() }
        server.configureVoice(.weType, manual: .f6)
        let option = try #require(MacVoiceShortcut(keyCodes: [61]))
        server.readVoiceShortcut = { _ in option }
        server.currentInputMethod = { .doubao }
        defaults.set(true, forKey: MacVoiceConfiguration.followKey)
        server.restoreVoiceSelection(observe: false)
        #expect(server.voice.method == .doubao)
        server.voiceInputActive = true
        server.currentInputMethod = { .weType }
        server.systemInputDidChange()
        server.triggerLocal(.voiceTrigger)
        #expect(executor.voiceShortcuts == [option])
        #expect(server.voice.method == .doubao)
        server.voiceInputActive = false
        server.refreshVoiceShortcut()
        #expect(server.voice.method == .weType)
        #expect(server.voice.shortcut == .f6)
    }

    @Test @MainActor
    func phoneRelayPinsInputMethodAndShortcutUntilStop() throws {
        final class Route: MicrophoneRoute {
            var hasReader = true
            var closed = false
            func prepare() -> String? { nil }
            func write(_ pcm: Data, first: Bool) -> Bool { true }
            func close() { closed = true }
        }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let executor = RecordingExecutor()
        let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "Mac" },
                                  observeWorkspace: false, commandScheduler: { $0() })
        defer { server.stop() }
        let shortcut = try #require(MacVoiceShortcut(keyCodes: [61]))
        let route = Route()
        server.makeMicrophoneRoute = { method in
            #expect(method == .doubao)
            return route
        }
        server.readVoiceShortcut = { _ in shortcut }
        server.currentInputMethod = { .doubao }
        server.setFollowsSystemInput(true)
        let transport = FakeHostTransport()
        let session = UUID(), id = UUID()
        server.registerSession(id: session, transport: transport)
        server.handleIncomingCommand(.hello(clientID: "phone-123", clientName: "Phone",
            protocolVersion: PadServiceConstants.protocolVersion), from: session)
        server.approvePendingDevice()
        let phone = MicrophoneWire()
        server.prepareMicrophoneSetup()
        server.handleIncomingCommand(.microphoneStart(id: id, publicKey: phone.publicKey), from: session)
        guard case let .microphoneReady(_, peer) = transport.sentCommands.last else {
            Issue.record("Missing microphone offer")
            return
        }
        #expect(executor.voiceShortcuts.isEmpty)
        var channel = try phone.channel(peer: peer, id: id)
        let packet = try channel.seal(Data([0, 0, 0, 0]))
        server.handleIncomingCommand(.microphoneAudio(id: id, packet: packet), from: session)
        #expect(executor.voiceShortcuts == [shortcut])
        server.readVoiceShortcut = { _ in .f6 }
        server.currentInputMethod = { .weType }
        server.systemInputDidChange()
        server.configureVoice(.weType)
        #expect(server.voice.method == .doubao)
        server.handleIncomingCommand(.microphoneStop(id: id, error: nil), from: session)
        #expect(executor.voiceShortcuts == [shortcut, shortcut])
        #expect(server.followsSystemInput)
        #expect(server.voice.method == .weType)
        server.triggerLocal(.voiceTrigger)
        #expect(route.closed)
        #expect(executor.voiceShortcuts == [shortcut, shortcut, .f6])
    }

    @Test @MainActor
    func microphoneRequiresApprovalAndValidAudio() throws {
        final class Route: MicrophoneRoute {
            var hasReader = true
            var prepared = false
            var samples = Data()
            var closed = false
            func prepare() -> String? { prepared = true; return nil }
            func write(_ pcm: Data, first: Bool) -> Bool { samples.append(pcm); return true }
            func close() { closed = true }
        }
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let executor = RecordingExecutor()
        let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "Mac" },
                                  observeWorkspace: false, commandScheduler: { $0() })
        let route = Route()
        server.makeMicrophoneRoute = { _ in route }
        let session = UUID(), id = UUID()
        let phone = MicrophoneWire()
        let transport = FakeHostTransport()
        server.registerSession(id: session, transport: transport)
        server.handleIncomingCommand(.hello(clientID: "phone-123", clientName: "Phone",
            protocolVersion: PadServiceConstants.protocolVersion), from: session)
        let start = PadCommand.microphoneStart(id: id, publicKey: phone.publicKey)
        server.handleIncomingCommand(start, from: session)
        #expect(!route.prepared)
        server.approvePendingDevice()
        let setup = Route()
        server.makeMicrophoneRoute = { _ in setup }
        server.prepareMicrophoneSetup()
        server.handleIncomingCommand(.keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false), from: session)
        #expect(setup.closed && !server.configuringMicrophone)
        #expect(executor.voiceShortcuts == [.f6])
        server.makeMicrophoneRoute = { _ in route }
        server.handleIncomingCommand(start, from: session)
        guard case let .microphoneReady(token, peer) = transport.sentCommands.last else {
            Issue.record("Missing microphone offer")
            return
        }
        #expect(token == id)
        #expect(executor.voiceShortcuts == [.f6])
        var channel = try phone.channel(peer: peer, id: id)
        let pcm = Data([1, 2, 3, 4])
        let packet = try channel.seal(pcm)
        server.handleIncomingCommand(.microphoneAudio(id: UUID(), packet: packet), from: session)
        #expect(executor.voiceShortcuts == [.f6])
        server.handleIncomingCommand(.microphoneAudio(id: id, packet: packet), from: session)
        server.handleIncomingCommand(.microphoneAudio(id: id, packet: try channel.seal(pcm)), from: session)
        #expect(route.samples == pcm + pcm)
        #expect(executor.voiceShortcuts == [.f6, .f6])
        server.stop()
        #expect(route.closed)
        #expect(executor.voiceShortcuts == [.f6, .f6, .f6])
    }

    @Test @MainActor
    func microphoneSetupAndMissingReader() throws {
        final class Route: MicrophoneRoute {
            var hasReader = false
            var closed = false
            func prepare() -> String? { nil }
            func write(_ pcm: Data, first: Bool) -> Bool { true }
            func close() { closed = true }
        }
        let route = Route()
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                                  hostNameProvider: { "Mac" }, observeWorkspace: false)
        server.makeMicrophoneRoute = { _ in route }
        server.prepareMicrophoneSetup()
        #expect(server.configuringMicrophone)
        let mic = try PhoneMicrophone(id: UUID(), peer: MicrophoneWire().publicKey, route: route, shortcut: .f6)
        #expect(!mic.readerTimedOut(at: .now + .seconds(10)))
        mic.markTriggered()
        #expect(!mic.readerTimedOut(at: .now))
        #expect(mic.readerTimedOut(at: .now + .seconds(4)))
        route.hasReader = true
        #expect(!mic.readerTimedOut(at: .now + .seconds(4)))
        server.stop()
        #expect(!server.configuringMicrophone && route.closed)
    }

    @Test func microphoneBufferAndWire() throws {
        let phone = MicrophoneWire(), mac = MicrophoneWire(), id = UUID()
        var sender = try phone.channel(peer: mac.publicKey, id: id)
        var receiver = try mac.channel(peer: phone.publicKey, id: id)
        let pcm = Data([0, 128, 0, 64])
        let packet = try sender.seal(pcm)
        #expect(try receiver.open(packet) == pcm)
        #expect(throws: (any Error).self) { try receiver.open(packet) }
        let buffer = MicrophoneBuffer()
        buffer.append(pcm)
        var output = [Float](repeating: 1, count: 6)
        output.withUnsafeMutableBufferPointer { buffer.render($0) }
        #expect(output == [-1, -1, 0.5, 0.5, 0, 0])
    }

    @Test("Rejects mismatched protocol version and closes session")
    @MainActor
    func rejectsProtocolMismatch() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )
        let sessionID = UUID()
        let transport = FakeHostTransport()
        #expect(server.registerSession(id: sessionID, transport: transport))

        server.handleIncomingCommand(
            .hello(clientID: "dev-1234", clientName: "OldPhone", protocolVersion: 99),
            from: sessionID
        )

        #expect(transport.isClosed)
        #expect(transport.sentCommands == [
            .helloAck(
                accepted: false,
                status: .protocolMismatch,
                hostName: "TestMac",
                protocolVersion: PadServiceConstants.protocolVersion,
                reason: "协议版本不兼容（Mac v\(PadServiceConstants.protocolVersion)，设备 v99）"
            ),
        ])
        #expect(executor.commands.isEmpty)
    }

    @Test("Bluetooth reminders require existing trust, explicit approval and matching session")
    @MainActor
    func reminderEnrollment() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }
        let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                                  hostNameProvider: { "TestMac" }, observeWorkspace: false,
                                  commandScheduler: { $0() })
        let id = UUID()
        let transport = FakeHostTransport()
        let phone = ReminderPairing()
        let request = UUID()
        let pair = PadCommand.reminderPair(request: request, publicKey: phone.publicKey)
        server.registerSession(id: id, transport: transport)
        server.handleIncomingCommand(.hello(clientID: "owner", clientName: "Phone",
                                            protocolVersion: PadServiceConstants.protocolVersion), from: id)
        server.handleIncomingCommand(pair, from: id)
        #expect(server.bluetoothReminder == nil)
        server.approvePendingDevice()
        #expect(server.bluetoothReminder == nil)
        server.handleIncomingCommand(.reminderPair(request: request, publicKey: Data()), from: id)
        #expect(server.bluetoothReminder == nil)
        server.handleIncomingCommand(pair, from: id)
        let pending = try #require(server.bluetoothReminder)
        guard case let .reminderOffer(received, service, key) = transport.sentCommands.last else {
            Issue.record("No reminder offer")
            return
        }
        #expect(request == received)
        #expect(service == pending.service)
        let link = try phone.link(service: service, peer: key)
        #expect(link.code == pending.code)
        server.approveReminder(service: UUID())
        #expect(!pending.approved)
        server.handleIncomingCommand(.reminderStop(service: UUID()), from: id)
        #expect(server.bluetoothReminder === pending)
        server.revokeTrustedDevice(id: "owner")
        #expect(server.bluetoothReminder == nil)
        #expect(transport.sentCommands.contains(.reminderStop(service: service)))
    }

    @Test("Blocks untrusted commands without disturbing existing authorized session")
    @MainActor
    func isolatesUntrustedDevice() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        // Pair trusted device first.
        let trustedID = UUID()
        let trustedTransport = FakeHostTransport()
        server.registerSession(id: trustedID, transport: trustedTransport)
        server.handleIncomingCommand(
            .hello(clientID: "trusted-abc123", clientName: "Owner iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()
        #expect(server.connectedClientID == "trusted-abc123")
        #expect(server.trustedDevices.count == 1)

        // Untrusted attacker connects.
        let rogueID = UUID()
        let rogueTransport = FakeHostTransport()
        server.registerSession(id: rogueID, transport: rogueTransport)
        server.handleIncomingCommand(
            .hello(clientID: "rogue-xyz999", clientName: "Unknown Phone", protocolVersion: PadServiceConstants.protocolVersion),
            from: rogueID
        )

        // Authorized owner must remain connected.
        #expect(!trustedTransport.isClosed)
        #expect(server.connectedClientID == "trusted-abc123")
        #expect(server.pendingDevice?.clientID == "rogue-xyz999")

        server.handleIncomingCommand(.dialogProbe(request: UUID()), from: rogueID)
        server.handleIncomingCommand(.dialogReply(id: UUID(), action: .confirm), from: rogueID)
        #expect(!rogueTransport.sentCommands.contains { if case .dialogState = $0 { true } else { false } })
        server.handleIncomingCommand(.smartAction(.confirm, target: "com.apple.Music"), from: rogueID)
        server.handleIncomingCommand(.focusCodexComposer, from: rogueID)
        #expect(executor.commands.isEmpty)

        // Rogue commands are blocked and pasteText receives explicit rejection ACK.
        server.handleIncomingCommand(.keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false), from: rogueID)
        server.handleIncomingCommand(.pasteText(requestID: "p-rogue", text: "evil", pressReturnAfter: true), from: rogueID)
        #expect(executor.commands.isEmpty)
        #expect(rogueTransport.sentCommands.contains(.pasteResult(requestID: "p-rogue", ok: false, message: "等待 Mac 端授权后才能发送")))

        server.handleIncomingCommand(.pasteImage(requestID: "blocked", data: Data([1]), targetBundleID: "app"), from: rogueID)
        #expect(executor.commands.isEmpty)
        #expect(rogueTransport.sentCommands.contains(.pasteResult(requestID: "blocked", ok: false, message: "等待 Mac 端授权后才能发送")))

        let transfer = UUID()
        let size = PadFileChunk.chunkBytes
        let first = PadFileChunk(transferID: transfer, name: "sample.docx", target: "app", total: size + 1,
                                 offset: 0, data: Data(repeating: 255, count: size))
        let last = PadFileChunk(transferID: transfer, name: first.name, target: first.target, total: first.total,
                                offset: size, data: Data([42]))
        server.handleIncomingCommand(.pasteFile(requestID: "blocked-file", chunk: first), from: rogueID)
        #expect(rogueTransport.sentCommands.contains(.pasteResult(requestID: "blocked-file", ok: false,
                                                                  message: "等待 Mac 端授权后才能发送")))
        // Rejecting rogue clears pending state and closes only rogue transport.
        server.rejectPendingDevice()
        #expect(rogueTransport.isClosed)
        #expect(!trustedTransport.isClosed)
        #expect(server.pendingDevice == nil)
        #expect(server.trustedDevices.count == 1)

        executor.setNextResult(PadCommandExecutionResult(ok: false))
        server.handleIncomingCommand(.focusCodexComposer, from: trustedID)
        try await requireEventually { trustedTransport.sentCommands.contains(.composerFocusFailed) }

        // Authorized device can paste and receives host execution ACK.
        executor.setNextResult(PadCommandExecutionResult(ok: false, message: "剪贴板保护已中止"))
        server.handleIncomingCommand(.pasteText(requestID: "p-ok", text: "hello", pressReturnAfter: false), from: trustedID)
        try await requireEventually {
            trustedTransport.sentCommands.contains(.pasteResult(requestID: "p-ok", ok: false, message: "剪贴板保护已中止"))
        }
        #expect(executor.commands.count == 2)
        #expect(executor.commands.first == .focusCodexComposer)
        executor.setNextResult(.init(ok: true))
        server.handleIncomingCommand(.pasteImage(requestID: "image", data: Data([1]), targetBundleID: "app"), from: trustedID)
        try await requireEventually {
            trustedTransport.sentCommands.contains(.pasteResult(requestID: "image", ok: true, message: nil))
        }
        server.handleIncomingCommand(.pasteFile(requestID: "missing", chunk: last), from: trustedID)
        #expect(trustedTransport.sentCommands.contains(.pasteResult(requestID: "missing", ok: false,
                                                                    message: "文件传输无效，请重新选择")))
        let frame = try PadFrameCodec.encode(.pasteFile(requestID: "first", chunk: first))
        server.handleIncomingCommand(try PadFrameCodec.decodePayload(Data(frame.dropFirst(4))), from: trustedID)
        #expect(executor.commands.count == 3)
        #expect(trustedTransport.sentCommands.contains(.pasteResult(requestID: "first", ok: true, message: nil)))
        server.handleIncomingCommand(.pasteFile(requestID: "last", chunk: last), from: trustedID)
        try await requireEventually {
            trustedTransport.sentCommands.contains(.pasteResult(requestID: "last", ok: true, message: nil))
        }
        var assembled = first
        assembled.data.append(last.data)
        #expect(executor.commands.last == .pasteFile(requestID: "last", chunk: assembled))

        executor.setNextResult(.init(ok: false, message: "未找到问答按钮"))
        server.handleIncomingCommand(.smartAction(.confirm, target: "com.apple.Music"), from: trustedID)
        try await requireEventually {
            trustedTransport.sentCommands.contains(.smartActionFailed(message: "未找到问答按钮"))
        }
        #expect(executor.commands.last == .smartAction(.confirm, target: "com.apple.Music"))
    }

    @Test("Supersedes prior pending request and enforces unauthenticated session limit")
    @MainActor
    func pendingReplacementAndSessionLimit() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let server = PadLANServer(
            executor: RecordingExecutor(),
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        let p1 = UUID()
        let t1 = FakeHostTransport()
        #expect(server.registerSession(id: p1, transport: t1))
        server.handleIncomingCommand(.hello(clientID: "pending-1", clientName: "Phone 1", protocolVersion: PadServiceConstants.protocolVersion), from: p1)
        #expect(server.pendingDevice?.clientID == "pending-1")

        let p2 = UUID()
        let t2 = FakeHostTransport()
        #expect(server.registerSession(id: p2, transport: t2))
        server.handleIncomingCommand(.hello(clientID: "pending-2", clientName: "Phone 2", protocolVersion: PadServiceConstants.protocolVersion), from: p2)
        #expect(t1.isClosed)
        #expect(!t2.isClosed)
        #expect(server.pendingDevice?.clientID == "pending-2")

        // Fill remaining unauthenticated slots up to limit (4 total unauthenticated, p2 holds 1).
        var extra: [FakeHostTransport] = []
        for _ in 0..<(PadLANServer.maxUnauthenticatedSessions - 1) {
            let t = FakeHostTransport()
            extra.append(t)
            #expect(server.registerSession(transport: t))
        }
        let overflow = FakeHostTransport()
        #expect(!server.registerSession(transport: overflow))
        #expect(overflow.isClosed)
        #expect(extra.allSatisfy { !$0.isClosed })
    }

    @Test("Persists approved devices and terminates session on revocation")
    @MainActor
    func persistenceAndRevocation() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server1 = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        let s1 = UUID()
        let t1 = FakeHostTransport()
        server1.registerSession(id: s1, transport: t1)
        server1.handleIncomingCommand(
            .hello(clientID: "iphone-000111", clientName: "My iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: s1
        )
        server1.approvePendingDevice()

        let firstID = defaults.string(forKey: "yunpad.hostInstallationID")
        #expect(firstID != nil)
        // New server instance loads trusted device and authorizes automatically.
        let server2 = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )
        let s2 = UUID()
        let t2 = FakeHostTransport()
        server2.registerSession(id: s2, transport: t2)
        server2.handleIncomingCommand(
            .hello(clientID: "iphone-000111", clientName: "My iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: s2
        )
        #expect(server2.pendingDevice == nil)
        #expect(server2.connectedClientID == "iphone-000111")
        #expect(t2.sentCommands.contains { command in
            if case let .helloAck(true, .authorized, _, _, nil, _, _, hostID?) = command { return hostID.uuidString == firstID }
            return false
        })

        // Revoking removes from persistence and closes active session.
        server2.revokeTrustedDevice(id: "iphone-000111")
        #expect(server2.trustedDevices.isEmpty)
        #expect(server2.connectedClientID == nil)
        #expect(t2.isClosed)
    }

    @Test("Disconnects immediately if a command arrives before hello")
    @MainActor
    func rejectsCommandBeforeHello() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )
        let sessionID = UUID()
        let transport = FakeHostTransport()
        server.registerSession(id: sessionID, transport: transport)
        server.handleIncomingCommand(.keyTap(keyCode: .space, modifiers: [], emitModifierFlagsChanged: false), from: sessionID)

        #expect(transport.isClosed)
        #expect(executor.commands.isEmpty)
    }

    @Test("Handles approval push, biometric response, rejection, untrusted guard, and disconnect cleanup")
    @MainActor
    func approvalPushAndReleaseTransientState() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        let ownerID = UUID()
        let ownerTransport = FakeHostTransport()
        server.registerSession(id: ownerID, transport: ownerTransport)
        server.handleIncomingCommand(
            .hello(clientID: "owner-bio", clientName: "Owner iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: ownerID
        )
        server.approvePendingDevice()

        var approvedOutcome: (Bool, Bool, String?)?
        let reqID = try #require(
            server.requestClientApproval(title: "确认操作", detail: "敏感指令", requireBiometric: true) { approved, bio, msg in
                approvedOutcome = (approved, bio, msg)
            }
        )
        #expect(server.pendingApprovalRequestID == reqID)

        // Untrusted client cannot spoof approvalResponse.
        let rogueID = UUID()
        let rogueTransport = FakeHostTransport()
        server.registerSession(id: rogueID, transport: rogueTransport)
        server.handleIncomingCommand(
            .hello(clientID: "rogue-bio", clientName: "Rogue", protocolVersion: PadServiceConstants.protocolVersion),
            from: rogueID
        )
        server.handleIncomingCommand(
            .approvalResponse(requestID: reqID, approved: true, authenticatedWithBiometrics: true, message: nil),
            from: rogueID
        )
        #expect(approvedOutcome == nil)
        #expect(server.pendingApprovalRequestID == reqID)

        // Authorized owner approves with biometrics.
        server.handleIncomingCommand(
            .approvalResponse(requestID: reqID, approved: true, authenticatedWithBiometrics: true, message: nil),
            from: ownerID
        )
        #expect(approvedOutcome?.0 == true)
        #expect(approvedOutcome?.1 == true)
        #expect(server.pendingApprovalRequestID == nil)
        #expect(server.lastApprovalStatus?.contains("面容/触控") == true)

        // Rejection updates status cleanly.
        var rejectOutcome: (Bool, Bool, String?)?
        let req2 = try #require(
            server.requestClientApproval(title: "再次确认", detail: "敏感指令", requireBiometric: true) { approved, bio, msg in
                rejectOutcome = (approved, bio, msg)
            }
        )
        server.handleIncomingCommand(
            .approvalResponse(requestID: req2, approved: false, authenticatedWithBiometrics: false, message: "用户取消"),
            from: ownerID
        )
        #expect(rejectOutcome?.0 == false)
        #expect(server.lastApprovalStatus?.contains("用户取消") == true)

        // Non-biometric approval cannot satisfy requireBiometric: true.
        var nonBioOutcome: (Bool, Bool, String?)?
        let nonBioReq = try #require(
            server.requestClientApproval(title: "强制生物识别", detail: "敏感操作", requireBiometric: true) { approved, bio, msg in
                nonBioOutcome = (approved, bio, msg)
            }
        )
        server.handleIncomingCommand(
            .approvalResponse(requestID: nonBioReq, approved: true, authenticatedWithBiometrics: false, message: nil),
            from: ownerID
        )
        #expect(nonBioOutcome?.0 == false)
        #expect(nonBioOutcome?.1 == false)
        #expect(server.lastApprovalStatus?.contains("面容/触控") == true)

        // Superseding emits approvalCancelled to client and runs superseded callback cleanly.
        var supersededOutcome: (Bool, Bool, String?)?
        let reqOld = try #require(
            server.requestClientApproval(title: "旧请求", detail: "将被覆盖", requireBiometric: true) { approved, bio, msg in
                supersededOutcome = (approved, bio, msg)
            }
        )
        _ = server.requestClientApproval(title: "新请求", detail: "覆盖旧请求", requireBiometric: true)
        #expect(supersededOutcome?.0 == false)
        #expect(ownerTransport.sentCommands.contains { command in
            if case .approvalCancelled(requestID: reqOld, _) = command { return true }
            return false
        })

        // Disconnect cancels pending approval and releases transient held mouse buttons.
        var disconnectOutcome: (Bool, Bool, String?)?
        _ = server.requestClientApproval(title: "断连测试", detail: "测试", requireBiometric: true) { approved, bio, msg in
            disconnectOutcome = (approved, bio, msg)
        }
        let releasesBefore = executor.releaseCount
        server.sessionDidClose(ownerID)
        #expect(disconnectOutcome?.0 == false)
        #expect(server.pendingApprovalRequestID == nil)
        #expect(executor.releaseCount == releasesBefore + 1)
    }
}

@Test @MainActor
func bufferedMotionPreservesOrderAndAuthorization() throws {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let executor = RecordingExecutor()
    let server = PadLANServer(
        executor: executor, defaults: defaults, hostNameProvider: { "TestMac" },
        observeWorkspace: false, commandScheduler: { $0() }
    )
    let id = UUID()
    server.registerSession(id: id, transport: FakeHostTransport())
    server.handleIncomingCommand(
        .hello(clientID: "motion-test", clientName: "Phone", protocolVersion: PadServiceConstants.protocolVersion),
        from: id
    )
    let step = PadCommand.pointerDelta(dx: 0.25, dy: -0.5)
    let reverse = PadCommand.pointerDelta(dx: -1, dy: -1)
    let click = PadCommand.mouseClick(button: .left)
    var batch = Data()
    for command in Array(repeating: step, count: 100) + [reverse, click, reverse] {
        batch.append(try PadFrameCodec.encode(command))
    }
    server.receiveData(batch, from: id)
    #expect(executor.commands.isEmpty)
    server.approvePendingDevice()
    server.receiveData(batch, from: id)
    #expect(executor.commands == [.pointerDelta(dx: 25, dy: -50), reverse, click, reverse])
    server.receiveData(try PadFrameCodec.encode(step), from: id)
    #expect(executor.commands.last == step)
}

@Test @MainActor
private func recoversFromBonjourFailureUntilStopped() async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                              hostNameProvider: { "RecoveryTest" }, observeWorkspace: false,
                              commandScheduler: { $0() })
    defer {
        server.stop()
        cleanupTestDefaults(defaults, suite: suite)
    }
    func waitForListener() async throws {
        for _ in 0..<300 {
            if server.listeningPort != nil { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(server.isRunning)
    }
    server.start()
    try await waitForListener()
    server.handleListenerState(.failed(.dns(Int32(kDNSServiceErr_ServiceNotRunning))))
    #expect(!server.isRunning)
    try await waitForListener()
    #expect(server.lastError == nil)
    server.handleListenerState(.failed(.dns(Int32(kDNSServiceErr_ServiceNotRunning))))
    server.stop()
    try await Task.sleep(for: .milliseconds(1300))
    #expect(!server.isRunning)
    #expect(server.listeningPort == nil)
}

@Test("Listener waiting state surfaces error and recovers on ready without tearing down")
@MainActor
private func listenerWaitingStateSurfacesAndRecovers() async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults, hostNameProvider: { "TestMac" },
                              observeWorkspace: false, commandScheduler: { $0() })
    defer {
        server.stop()
        cleanupTestDefaults(defaults, suite: suite)
    }
    server.start()
    for _ in 0..<300 {
        if server.listeningPort != nil { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let initialPort = try #require(server.listeningPort)
    #expect(server.isRunning)

    server.handleListenerState(.waiting(.dns(Int32(kDNSServiceErr_PolicyDenied))))
    #expect(!server.isRunning)
    #expect(server.listeningPort == nil)
    #expect(server.lastError != nil)

    server.handleListenerState(.ready)
    #expect(server.isRunning)
    #expect(server.listeningPort == initialPort)
    #expect(server.lastError == nil)
}

@Test("Listener releases peer-to-peer advertising on non-AWDL authorized links and restores on disconnect")
@MainActor
private func listenerReleasesPeerToPeerOnNonAWDLLink() async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults, hostNameProvider: { "TestMac" },
                              observeWorkspace: false, commandScheduler: { $0() })
    defer {
        server.stop()
        cleanupTestDefaults(defaults, suite: suite)
    }
    func waitForListenerReady() async throws {
        for _ in 0..<300 {
            if server.isRunning, server.listeningPort != nil { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(server.isRunning)
    }

    server.start()
    try await waitForListenerReady()
    #expect(server.isPeerToPeerAdvertising)

    let sessionID = UUID()
    let usbTransport = FakeHostTransport(
        linkInfo: PadLinkInfo(medium: .usbOrWired, interfaceName: "en9", remoteAddress: "fe80::5", peerToPeerActive: true)
    )
    server.registerSession(id: sessionID, transport: usbTransport)
    server.handleIncomingCommand(
        .hello(clientID: "iphone-usb", clientName: "My iPhone", protocolVersion: PadServiceConstants.protocolVersion),
        from: sessionID
    )
    server.approvePendingDevice(id: sessionID)
    try await waitForListenerReady()
    #expect(!server.isPeerToPeerAdvertising)
    #expect(server.linkInfo?.medium == .usbOrWired)

    server.sessionDidClose(sessionID)
    try await waitForListenerReady()
    #expect(server.isPeerToPeerAdvertising)
    #expect(server.linkInfo == nil)
}

@Test @MainActor
private func loopbackMotion() async throws {
    let (defaults, suite) = makeIsolatedDefaults()
    let executor = RecordingExecutor()
    let server = PadLANServer(executor: executor, defaults: defaults, hostNameProvider: { "TestMac" },
                              observeWorkspace: false, commandScheduler: { $0() })
    let client = PadLANClient(clientName: "Loopback", defaults: defaults)
    defer {
        client.disconnect()
        server.stop()
        cleanupTestDefaults(defaults, suite: suite)
    }
    func eventually(_ check: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(check(), sourceLocation: sourceLocation)
    }
    server.start()
    try await eventually { server.listeningPort != nil }
    let port = try #require(server.listeningPort.flatMap(NWEndpoint.Port.init(rawValue:)))
    client.connect(to: PadDiscoveredHost(name: "TestMac", endpoint: .hostPort(host: "127.0.0.1", port: port)))
    try await eventually { server.pendingDevice != nil }
    #expect(!client.usingMotionUDP)
    server.approvePendingDevice()
    try await eventually { client.usingMotionUDP }
    let move = PadCommand.pointerDelta(dx: 2, dy: -3)
    #expect(client.send(move))
    try await eventually { executor.commands == [move] }
    let commands: [PadCommand] = [
        .mouseClick(button: .left), PadDeckProfile.copy.command, PadQueueShortcut.shiftEnter.command,
        .mouseButton(button: .left, isDown: true), move,
        .mouseButton(button: .left, isDown: false), .mouseClick(button: .right),
        .scrollDelta(dx: 0, dy: 0, phase: .began), .scrollDelta(dx: 0, dy: 8, phase: .changed),
        .scrollDelta(dx: 0, dy: 0, phase: .ended), .modifierTap(keyCode: .leftShift)
    ]
    for command in commands { #expect(client.send(command)) }
    try await eventually { executor.commands.count >= commands.count + 1 }
    try await Task.sleep(for: .milliseconds(200))
    #expect(executor.commands == [move] + commands)
    #expect(client.usingMotionUDP)
    client.disconnect()
    #expect(!client.usingMotionUDP)
}

@Test func motionPacketLossAndAuthentication() throws {
    let wire = MotionWire(key: MotionWire.newKey())
    var source = PadMotionSnapshot(epoch: 3)
    var receiver = source
    #expect(source.append(.pointerDelta(dx: 3, dy: 1)) == true)
    let stale = source
    #expect(source.append(.pointerDelta(dx: 4, dy: -3)) == true)
    #expect(source.append(.scrollDelta(dx: 0, dy: 7, phase: .changed)) == true)
    #expect(source.append(.mouseClick(button: .left)) == false)
    let packet = wire.encode(source)
    #expect(packet.count == 80)
    #expect(MotionWire(key: MotionWire.newKey()).decode(packet) == nil)
    var corrupted = packet
    corrupted[10] ^= 1
    #expect(wire.decode(corrupted) == nil)
    #expect(wire.decode(packet.dropLast()) == nil)
    let decoded = try #require(wire.decode(packet))
    #expect(receiver.consume(decoded) == [.pointerDelta(dx: 7, dy: -2), .scrollDelta(dx: 0, dy: 7, phase: .changed)])
    #expect(receiver.consume(stale).isEmpty)
    #expect(receiver.consume(decoded).isEmpty)
    receiver = PadMotionSnapshot(epoch: 4)
    #expect(receiver.consume(decoded).isEmpty)
}

@Test @MainActor
private func udpTimeoutRepairsTailAndFallsBack() async throws {
    let queue = DispatchQueue(label: "fun.yunle.pad.test.motion")
    var controls: [PadCommand] = []
    var sender: MotionSender?
    let listener = try MotionListener(queue: queue) { port, key in
        guard let port = NWEndpoint.Port(rawValue: port) else { return }
        sender = MotionSender(host: "127.0.0.1", port: port, key: key, queue: queue) {
            controls.append($0)
        }
    } apply: { sample in
        // Permit only the initial probe, then simulate a black hole.
        sample.epoch == 0
    }
    defer { sender?.stop(); listener.stop() }
    for _ in 0..<400 {
        if sender?.active == true { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    let channel = try #require(sender)
    let step = PadCommand.pointerDelta(dx: 1, dy: 2)
    try #require(channel.send(step))
    #expect(!channel.send(.mouseClick(button: .left)))
    #expect(!channel.send(.modifierTap(keyCode: .leftShift)))
    #expect(!channel.send(.scrollDelta(dx: 0, dy: 0, phase: .began)))
    #expect(channel.send(.scrollDelta(dx: 0, dy: 3, phase: .changed)))
    for _ in 0..<200 {
        if !channel.active { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(!channel.send(step))
    var expected = PadMotionSnapshot(epoch: 1)
    _ = expected.append(step)
    _ = expected.append(.scrollDelta(dx: 0, dy: 3, phase: .changed))
    #expect(controls == [.motionStart(epoch: 1), .motionSync(expected)])
}
#endif

#if os(macOS)
@Test @MainActor func applicationIconThumbnailIsBounded() throws {
    let icon = try #require(NSImage(named: NSImage.applicationIconName))
    let data = try #require(PadLANServer.thumbnail(icon))
    let bitmap = try #require(NSBitmapImageRep(data: data))
    #expect(bitmap.pixelsWide == 48)
    #expect(bitmap.pixelsHigh == 48)
    #expect(data.count <= 16_384)
}

@Suite("PadHostCore Media Keys")
struct PadHostMediaKeyTests {
    @Test("Builds paired down/up system-defined events for volume up, down, and mute")
    func mediaKeySpecsAndPosting() {
        let cases: [(PadMediaKey, Int32)] = [
            (.volumeUp, 0),
            (.volumeDown, 1),
            (.mute, 7),
        ]

        for (mediaKey, expectedType) in cases {
            let lock = NSLock()
            nonisolated(unsafe) var builtSpecs: [PadKeyboardEventSpec] = []
            let posted = LockedCounter()
            let injector = MacCGEventInjector(
                accessibilityProvider: { true },
                eventBuilder: { spec in
                    lock.withLock { builtSpecs.append(spec) }
                    return CGEvent(
                        keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                        virtualKey: 0,
                        keyDown: true
                    )
                },
                eventPoster: { _ in _ = posted.next() }
            )

            let result = injector.execute(.mediaKey(mediaKey))
            #expect(result.ok)
            #expect(lock.withLock { builtSpecs } == [
                .systemDefinedKey(keyType: expectedType, isDown: true, delayAfterUs: 25_000),
                .systemDefinedKey(keyType: expectedType, isDown: false, delayAfterUs: 0),
            ])
            #expect(posted.value == 2)
        }
    }

    @Test("Aborts posting media key pair if either event construction returns nil")
    func mediaKeyPreflightAbort() {
        for failAt in [0, 1] {
            let buildIndex = LockedCounter()
            let posted = LockedCounter()
            let injector = MacCGEventInjector(
                accessibilityProvider: { true },
                eventBuilder: { _ in
                    if buildIndex.next() == failAt {
                        return nil
                    }
                    return CGEvent(
                        keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                        virtualKey: 0,
                        keyDown: true
                    )
                },
                eventPoster: { _ in _ = posted.next() }
            )

            let result = injector.execute(.mediaKey(.volumeUp))
            #expect(!result.ok)
            #expect(posted.value == 0)
        }
    }

    @Test("Server advertises mediaKeys in hostState and executes mediaKey only for authorized sessions")
    @MainActor
    func serverMediaKeyAuthorization() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() }
        )

        let trustedID = UUID()
        let trustedTransport = FakeHostTransport()
        server.registerSession(id: trustedID, transport: trustedTransport)
        server.handleIncomingCommand(
            .hello(clientID: "media-owner-123", clientName: "Owner iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()

        let advertisedMediaKeys = trustedTransport.sentCommands.contains { command in
            if case let .hostState(_, _, _, _, _, mediaKeys, imagePaste, screenCapture, liveView, bracketKeys, composerFocus, _, appSwitcher, _, _, _, _, _, _, _, _, _, wakeDisplay, sleepControl, _) = command {
                return sleepControl == true && wakeDisplay == true && mediaKeys == true && imagePaste == true && screenCapture == true && liveView == true && bracketKeys == true && composerFocus == true && appSwitcher == true
            }
            return false
        }
        #expect(advertisedMediaKeys)

        let rogueID = UUID()
        let rogueTransport = FakeHostTransport()
        server.registerSession(id: rogueID, transport: rogueTransport)
        server.handleIncomingCommand(
            .hello(clientID: "media-rogue-456", clientName: "Rogue Phone", protocolVersion: PadServiceConstants.protocolVersion),
            from: rogueID
        )
        server.handleIncomingCommand(.sleepDisplay, from: rogueID)
        server.handleIncomingCommand(.sleepMac, from: rogueID)
        server.handleIncomingCommand(.mediaKey(.mute), from: rogueID)
        #expect(executor.commands.isEmpty)

        server.handleIncomingCommand(.mediaKey(.volumeUp), from: trustedID)
        #expect(executor.commands == [.mediaKey(.volumeUp)])
        server.handleIncomingCommand(.sleepDisplay, from: trustedID)
        server.handleIncomingCommand(.sleepMac, from: trustedID)
        #expect(executor.commands.suffix(2) == [.sleepDisplay, .sleepMac])
    }
}

private final class MockScreenCaptureProvider: PadScreenCaptureProviding, @unchecked Sendable {
    private let lock = NSLock()
    var permission: Bool
    var promptCalls = 0
    var captureCalls = 0
    var recognizeCalls = 0
    var imageToReturn: CGImage
    var ocrText = "Recognized Error Line"

    init(permission: Bool, image: CGImage) {
        self.permission = permission
        self.imageToReturn = image
    }

    var hasScreenCapturePermission: Bool {
        lock.withLock { permission }
    }

    func requestScreenCapturePermission() -> Bool {
        lock.withLock {
            promptCalls += 1
            return permission
        }
    }

    func captureScreen(preferredDisplayID: UInt32?) async throws -> PadCapturedScreen {
        let shouldThrow = lock.withLock { () -> Bool in
            captureCalls += 1
            return !permission
        }
        if shouldThrow {
            throw PadScreenCaptureProviderError.permissionDenied
        }
        let displayID = preferredDisplayID ?? 1
        let displays = [PadCaptureDisplay(id: displayID, name: "Mock Display", pixelWidth: imageToReturn.width, pixelHeight: imageToReturn.height, isPrimary: true)]
        let windows = [PadCaptureWindow(title: "Codex", frame: PadNormalizedRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))]
        return PadCapturedScreen(displayID: displayID, displays: displays, fullImage: imageToReturn, windows: windows)
    }

    func recognizeText(in image: CGImage) async throws -> String {
        lock.withLock {
            recognizeCalls += 1
            return ocrText
        }
    }
}

private final class RecordingCaptureExecutor: PadCommandExecutor, @unchecked Sendable {
    private let lock = NSLock()
    var copiedPNGs: [Data] = []
    var copiedTexts: [String] = []
    var pastedPNGs: [(Data, String?)] = []
    var pastedTexts: [String] = []

    func execute(_ command: PadCommand) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: true)
    }

    func copyPNGToClipboard(_ pngData: Data) -> PadCommandExecutionResult {
        lock.withLock { copiedPNGs.append(pngData) }
        return PadCommandExecutionResult(ok: true)
    }

    func copyTextToClipboard(_ text: String) -> PadCommandExecutionResult {
        lock.withLock { copiedTexts.append(text) }
        return PadCommandExecutionResult(ok: true)
    }

    func pasteCapturedPNG(_ pngData: Data, targetBundleID: String?) -> PadCommandExecutionResult {
        lock.withLock { pastedPNGs.append((pngData, targetBundleID)) }
        return PadCommandExecutionResult(ok: true)
    }

    func pasteCapturedText(_ text: String) -> PadCommandExecutionResult {
        lock.withLock { pastedTexts.append(text) }
        return PadCommandExecutionResult(ok: true)
    }
}

private func makeFourQuadrantImage(width: Int = 200, height: Int = 200) -> CGImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let hw = width / 2
    let hh = height / 2
    // CGContext origin is bottom-left:
    // Top-left (red): y = hh..height, x = 0..hw
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: hh, width: hw, height: hh))
    // Top-right (green): y = hh..height, x = hw..width
    ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: hw, y: hh, width: hw, height: hh))
    // Bottom-left (blue): y = 0..hh, x = 0..hw
    ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: hw, height: hh))
    // Bottom-right (yellow): y = 0..hh, x = hw..width
    ctx.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: hw, y: 0, width: hw, height: hh))
    return ctx.makeImage()!
}

private func sampleRGBA(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    var pixel = [UInt8](repeating: 0, count: 4)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: &pixel,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    // Draw so that top-left source pixel (x, y) lands at (0, 0).
    let drawX = -CGFloat(x)
    let drawY = CGFloat(y - (image.height - 1))
    ctx.draw(image, in: CGRect(x: drawX, y: drawY, width: CGFloat(image.width), height: CGFloat(image.height)))
    return (pixel[0], pixel[1], pixel[2], pixel[3])
}

@Suite("PadHostCore Screen Capture")
struct PadHostScreenCaptureTests {
    @Test("Crop preserves exact top-left coordinate orientation and renders aligned red annotation")
    func cropAndAnnotationCoordinates() throws {
        let image = makeFourQuadrantImage(width: 200, height: 200)

        // Crop top-left quadrant (red).
        let topLeft = try #require(PadScreenCaptureProcessor.cropAndRender(
            image: image,
            cropRect: PadNormalizedRect(x: 0.0, y: 0.0, width: 0.5, height: 0.5),
            annotations: []
        ))
        let tlPixel = sampleRGBA(topLeft, x: 50, y: 50)
        #expect(tlPixel.r > 240 && tlPixel.g < 20 && tlPixel.b < 20)

        // Crop bottom-right quadrant (yellow) and draw a red horizontal stroke across its center (top-left y = 0.75).
        let stroke = PadCaptureAnnotation(
            points: [PadNormalizedPoint(x: 0.55, y: 0.75), PadNormalizedPoint(x: 0.95, y: 0.75)],
            color: .red,
            lineWidthFraction: 0.02
        )
        let bottomRight = try #require(PadScreenCaptureProcessor.cropAndRender(
            image: image,
            cropRect: PadNormalizedRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
            annotations: [stroke]
        ))
        let bgPixel = sampleRGBA(bottomRight, x: 50, y: 10)
        #expect(bgPixel.r > 240 && bgPixel.g > 240 && bgPixel.b < 20)
        let strokePixel = sampleRGBA(bottomRight, x: 50, y: 50)
        #expect(strokePixel.r > 200 && strokePixel.g < 100 && strokePixel.b < 100)

        let preview = try #require(PadScreenCaptureProcessor.encodePreviewJPEG(from: image))
        #expect(preview.count <= PadServiceConstants.maxCapturePreviewBytes)
        let exported = try #require(PadScreenCaptureProcessor.encodeExportForClient(from: bottomRight))
        #expect(exported.count <= PadServiceConstants.maxCaptureExportBytes)
    }

    @Test("Clipboard copy helpers validate changeCount ownership and propagate write failures")
    @MainActor
    func clipboardCopyHelpers() {
        let pasteboard = FakePasteboardAccess()
        let injector = MacCGEventInjector(
            pasteboardFactory: { pasteboard },
            accessibilityProvider: { true }
        )

        #expect(injector.copyPNGToClipboard(Data([1, 2, 3, 4])).ok)
        #expect(pasteboard.writtenImage == Data([1, 2, 3, 4]))

        #expect(injector.copyTextToClipboard("hello ocr").ok)
        #expect(pasteboard.writtenStrings.last == "hello ocr")

        pasteboard.setStringResult = false
        let failed = injector.copyTextToClipboard("should fail")
        #expect(!failed.ok)
    }

    @Test("Server blocks unauthorized capture, returns permissionDenied without prompting, and handles full commit lifecycle")
    @MainActor
    func serverCaptureLifecycle() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let image = makeFourQuadrantImage(width: 160, height: 120)
        let provider = MockScreenCaptureProvider(permission: false, image: image)
        let executor = RecordingCaptureExecutor()
        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "CaptureMac" },
            observeWorkspace: false,
            commandScheduler: { $0() },
            screenCaptureProvider: provider
        )

        let rogueID = UUID()
        let rogueTransport = FakeHostTransport()
        server.registerSession(id: rogueID, transport: rogueTransport)
        server.handleIncomingCommand(
            .hello(clientID: "cap-rogue-111", clientName: "Rogue", protocolVersion: PadServiceConstants.protocolVersion),
            from: rogueID
        )
        server.handleIncomingCommand(.screenCaptureRequest(requestID: "blocked"), from: rogueID)
        #expect(provider.captureCalls == 0)
        #expect(provider.promptCalls == 0)

        let trustedID = UUID()
        let trustedTransport = FakeHostTransport()
        server.registerSession(id: trustedID, transport: trustedTransport)
        server.handleIncomingCommand(
            .hello(clientID: "cap-owner-222", clientName: "Owner", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()

        // Without permission and requestPermissionPrompt=false: never prompts or invokes callback, returns .permissionDenied.
        var permissionGuideNotifications = 0
        server.onScreenCapturePermissionRequested = {
            permissionGuideNotifications += 1
        }
        server.handleIncomingCommand(.screenCaptureRequest(requestID: "no-perm", requestPermissionPrompt: false), from: trustedID)
        #expect(provider.promptCalls == 0)
        #expect(permissionGuideNotifications == 0)
        #expect(trustedTransport.sentCommands.contains { command in
            if case let .screenCaptureError(reqID, reason, _) = command {
                return reqID == "no-perm" && reason == .permissionDenied
            }
            return false
        })

        // With requestPermissionPrompt=true: calls requestScreenCapturePermission() and triggers Mac guidance callback.
        server.handleIncomingCommand(.screenCaptureRequest(requestID: "prompt-perm", requestPermissionPrompt: true), from: trustedID)
        #expect(provider.promptCalls == 1)
        #expect(permissionGuideNotifications == 1)
        #expect(trustedTransport.sentCommands.contains { command in
            if case let .screenCaptureError(reqID, reason, _) = command {
                return reqID == "prompt-perm" && reason == .permissionDenied
            }
            return false
        })

        // Grant permission and capture a frame.
        provider.permission = true
        server.handleIncomingCommand(.screenCaptureRequest(requestID: "ok-cap"), from: trustedID)
        let frameDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        var capturedID: String?
        while ContinuousClock.now < frameDeadline {
            if let found = trustedTransport.sentCommands.compactMap({ cmd -> String? in
                if case let .screenCaptureFrame(req, cap, _, _, w, h, windows, data) = cmd, req == "ok-cap" {
                    #expect(w == 160 && h == 120 && windows.count == 1 && !data.isEmpty)
                    return cap
                }
                return nil
            }).first {
                capturedID = found
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let captureID = try #require(capturedID)

        // Commit copy, paste, ocrCopy, ocrPaste, exportToClient.
        let crop = PadNormalizedRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-copy", captureID: captureID, cropRect: crop, annotations: [], action: .copyToClipboard, targetBundleID: nil), from: trustedID)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-paste", captureID: captureID, cropRect: crop, annotations: [], action: .pasteToFrontmostApp, targetBundleID: "com.openai.codex"), from: trustedID)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-ocr-copy", captureID: captureID, cropRect: crop, annotations: [], action: .ocrCopy, targetBundleID: nil), from: trustedID)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-ocr-paste", captureID: captureID, cropRect: crop, annotations: [], action: .ocrPaste, targetBundleID: nil), from: trustedID)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-export", captureID: captureID, cropRect: crop, annotations: [], action: .exportToClient, targetBundleID: nil), from: trustedID)

        let commitDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < commitDeadline {
            let ids = Set(trustedTransport.sentCommands.compactMap { cmd -> String? in
                if case let .screenCaptureCommitResult(req, ok, _, _, _) = cmd, ok { return req }
                return nil
            })
            if ids.isSuperset(of: ["c-copy", "c-paste", "c-ocr-copy", "c-ocr-paste", "c-export"]) {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(executor.copiedPNGs.count == 1)
        #expect(executor.pastedPNGs.count == 1)
        #expect(executor.pastedPNGs.first?.1 == "com.openai.codex")
        #expect(executor.copiedTexts == ["Recognized Error Line"])
        #expect(executor.pastedTexts == ["Recognized Error Line"])
        #expect(trustedTransport.sentCommands.contains { cmd in
            if case let .screenCaptureCommitResult(req, ok, _, _, img) = cmd {
                return req == "c-export" && ok && (img?.isEmpty == false)
            }
            return false
        })

        // Cancel evicts frame so subsequent commits fail cleanly.
        server.handleIncomingCommand(.screenCaptureCancel(captureID: captureID), from: trustedID)
        server.handleIncomingCommand(.screenCaptureCommit(requestID: "c-stale", captureID: captureID, cropRect: crop, annotations: [], action: .copyToClipboard, targetBundleID: nil), from: trustedID)
        #expect(trustedTransport.sentCommands.contains { cmd in
            if case let .screenCaptureCommitResult(req, ok, _, _, _) = cmd {
                return req == "c-stale" && !ok
            }
            return false
        })
    }
}

@Suite("PadHostLiveView")
struct PadHostLiveViewTests {
    private final class MockLiveViewSession: PadLiveViewHostSession, @unchecked Sendable {
        let streamID: String
        let port: UInt16
        let key: Data
        private let lock = NSLock()
        private var _snapshot: PadLiveViewHostSnapshot
        private(set) var stopped = false
        private(set) var keyframeRequests = 0
        private(set) var updatedConfigs: [PadLiveViewConfig] = []

        var currentSnapshot: PadLiveViewHostSnapshot {
            lock.withLock { _snapshot }
        }

        init(streamID: String, port: UInt16, key: Data, snapshot: PadLiveViewHostSnapshot) {
            self.streamID = streamID
            self.port = port
            self.key = key
            self._snapshot = snapshot
        }

        func setSnapshot(_ snapshot: PadLiveViewHostSnapshot) {
            lock.withLock { _snapshot = snapshot }
        }

        func update(config: PadLiveViewConfig) async {
            lock.withLock { updatedConfigs.append(config) }
        }

        func notifyFrontmostAppChanged() async {}

        func requestKeyframe() {
            lock.withLock { keyframeRequests += 1 }
        }

        func stop() {
            lock.withLock { stopped = true }
        }
    }

    private final class MockLiveViewProvider: PadLiveViewProviding, @unchecked Sendable {
        private let lock = NSLock()
        private var _permitted: Bool
        var hasScreenCapturePermission: Bool { lock.withLock { _permitted } }
        var targets: [PadLiveViewTargetItem]
        private var _requestedPeerToPeer: Bool?
        var requestedPeerToPeer: Bool? { lock.withLock { _requestedPeerToPeer } }
        var lastSession: MockLiveViewSession?
        var createdSessions: [MockLiveViewSession] = []
        var onStart: (@Sendable (String, PadLiveViewConfig) async throws -> MockLiveViewSession)?

        init(permitted: Bool, targets: [PadLiveViewTargetItem] = []) {
            self._permitted = permitted
            self.targets = targets
        }

        func setPermitted(_ value: Bool) {
            lock.withLock { _permitted = value }
        }

        @discardableResult
        func requestScreenCapturePermission() -> Bool {
            hasScreenCapturePermission
        }

        func listTargets() async throws -> [PadLiveViewTargetItem] {
            guard hasScreenCapturePermission else { throw PadLiveViewProviderError.permissionDenied }
            return targets
        }

        func startLiveView(
            streamID: String,
            config: PadLiveViewConfig,
            includePeerToPeer: Bool,
            onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
        ) async throws -> any PadLiveViewHostSession {
            lock.withLock { _requestedPeerToPeer = includePeerToPeer }
            return try await startLiveView(streamID: streamID, config: config, onEvent: onEvent)
        }

        func startLiveView(
            streamID: String,
            config: PadLiveViewConfig,
            onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
        ) async throws -> any PadLiveViewHostSession {
            guard hasScreenCapturePermission else { throw PadLiveViewProviderError.permissionDenied }
            if let onStart {
                let session = try await onStart(streamID, config)
                lock.withLock {
                    lastSession = session
                    createdSessions.append(session)
                }
                return session
            }
            let meta = PadLiveViewMetadata(
                streamID: streamID,
                target: config.target,
                resolvedTitle: "Codex",
                resolvedBundleID: "com.openai.codex",
                resolvedWindowID: 99,
                resolvedDisplayID: 1,
                sourcePixelWidth: 1280,
                sourcePixelHeight: 800,
                status: .streaming
            )
            let snapshot = PadLiveViewHostSnapshot(
                metadata: meta,
                globalFrame: CGRect(x: 100, y: 200, width: 1000, height: 600)
            )
            let session = MockLiveViewSession(
                streamID: streamID,
                port: 49999,
                key: LiveViewWire.newKey(),
                snapshot: snapshot
            )
            lock.withLock {
                lastSession = session
                createdSessions.append(session)
            }
            return session
        }
    }

    private final class RecordingLiveViewExecutor: PadCommandExecutor, @unchecked Sendable {
        private let lock = NSLock()
        var pointers: [(CGPoint, PadLiveViewPointerAction, String?, UInt32?)] = []
        var scrolls: [(CGPoint, Double, Double, PadScrollPhase, String?, UInt32?)] = []
        var activatedBundles: [String] = []
        var releaseCalls = 0

        @discardableResult
        func execute(_ command: PadCommand) -> PadCommandExecutionResult {
            PadCommandExecutionResult(ok: true)
        }

        func releaseTransientInputState() {
            lock.withLock { releaseCalls += 1 }
        }

        @discardableResult
        func liveViewPointer(at globalPoint: CGPoint, action: PadLiveViewPointerAction, targetBundleID: String?, targetWindowID: UInt32?) -> Bool {
            lock.withLock { pointers.append((globalPoint, action, targetBundleID, targetWindowID)) }
            return true
        }

        @discardableResult
        func liveViewScroll(at globalPoint: CGPoint, dx: Double, dy: Double, phase: PadScrollPhase, targetBundleID: String?, targetWindowID: UInt32?) -> Bool {
            lock.withLock { scrolls.append((globalPoint, dx, dy, phase, targetBundleID, targetWindowID)) }
            return true
        }

        @discardableResult
        func activateApplication(bundleID: String) -> Bool {
            lock.withLock { activatedBundles.append(bundleID) }
            return true
        }
    }

    private func makeMockSession(streamID: String, title: String = "Codex", port: UInt16 = 49999) -> MockLiveViewSession {
        let meta = PadLiveViewMetadata(
            streamID: streamID,
            target: .followFrontmost,
            resolvedTitle: title,
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 99,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .streaming
        )
        return MockLiveViewSession(
            streamID: streamID,
            port: port,
            key: LiveViewWire.newKey(),
            snapshot: PadLiveViewHostSnapshot(
                metadata: meta,
                globalFrame: CGRect(x: 100, y: 200, width: 1000, height: 600)
            )
        )
    }

    @Test("LiveViewWire encrypts, authenticates handshakes, deframes 1-byte chunks, and rejects tampering")
    func liveViewWireRoundTripAndGuards() throws {
        let key = LiveViewWire.newKey()
        let wire = LiveViewWire(key: key)
        let handshake = wire.makeAuthHandshake(streamID: "s-1")
        #expect(handshake.count == LiveViewWire.handshakeLength)
        #expect(wire.verifyAuthHandshake(handshake, streamID: "s-1"))
        #expect(!wire.verifyAuthHandshake(handshake, streamID: "s-2"))
        #expect(!wire.verifyAuthHandshake(Data(repeating: 0, count: LiveViewWire.handshakeLength), streamID: "s-1"))

        let params = LiveViewH264ParameterSets(
            sps: [Data([0x67, 0x4D, 0x00, 0x28])],
            pps: [Data([0x68, 0xEE, 0x3C, 0x80])]
        )
        let encodedParams = params.encode()
        #expect(LiveViewH264ParameterSets.decode(encodedParams) == params)

        let packet = LiveViewPacket(
            kind: .h264VideoFrame,
            isKeyframe: true,
            width: 1280,
            height: 800,
            sequence: 7,
            timestampUs: 123_456,
            payload: Data([0, 0, 0, 4, 0x65, 0x88, 0x84, 0x21])
        )
        let frame = try wire.encodeFrame(packet)
        var streamBuffer = LiveViewStreamBuffer(wire: wire)
        var decoded: [LiveViewPacket] = []
        for byte in frame {
            decoded.append(contentsOf: try streamBuffer.append(Data([byte])))
        }
        #expect(decoded == [packet])

        // Oversized packet length rejected safely.
        var badHeader = Data()
        var oversized = UInt32(PadLiveViewLimits.maxPacketBytes + 1).bigEndian
        withUnsafeBytes(of: &oversized) { badHeader.append(contentsOf: $0) }
        var badBuffer = LiveViewStreamBuffer(wire: wire)
        #expect(throws: LiveViewWireError.invalidPacketLength(PadLiveViewLimits.maxPacketBytes + 1)) {
            _ = try badBuffer.append(badHeader)
        }

        // Tampered ciphertext rejected by AES-GCM authentication tag.
        var tampered = frame
        tampered[tampered.count - 1] ^= 0xFF
        var tamperBuffer = LiveViewStreamBuffer(wire: wire)
        #expect(throws: (any Error).self) {
            _ = try tamperBuffer.append(tampered)
        }
    }

    @Test("Timestamp tracker enforces strictly monotonic PTS and backpressure gate caps keyframes")
    func timestampAndBackpressureInvariants() {
        var pts = LiveViewH264TimestampTracker()
        let t1 = pts.nextPTS(requestedUs: 1000)
        let t2 = pts.nextPTS(requestedUs: 1000)
        let t3 = pts.nextPTS(requestedUs: 500)
        let t4 = pts.nextPTS(requestedUs: 5000)
        #expect(t1 == 1000)
        #expect(t2 > t1)
        #expect(t3 > t2)
        #expect(t4 == 5000)

        var gate = LiveViewBackpressureGate(maxInFlightFrames: 2)
        let d1 = gate.admitVideoFrame(isKeyframe: true)
        let d2 = gate.admitVideoFrame(isKeyframe: false)
        // Even an IDR keyframe is capped while 2 video frames are in flight.
        let d3 = gate.admitVideoFrame(isKeyframe: true)
        #expect(d1 == .send)
        #expect(d2 == .send)
        #expect(d3 == .drop)
        #expect(gate.needsKeyframeRecovery)
        #expect(gate.awaitingRecoveryIDR)

        // Drain 1 frame: still waiting for full drain before requesting recovery.
        let r1 = gate.markFrameCompleted()
        #expect(!r1)
        // Dependent P-frame stays suppressed while awaiting recovery IDR.
        let d4 = gate.admitVideoFrame(isKeyframe: false)
        #expect(d4 == .drop)
        // Drain last frame: triggers exactly one recovery request.
        let r2 = gate.markFrameCompleted()
        #expect(r2)
        #expect(!gate.needsKeyframeRecovery)
        // Recovery IDR clears awaitingRecoveryIDR.
        let d5 = gate.admitVideoFrame(isKeyframe: true)
        #expect(d5 == .send)
        #expect(!gate.awaitingRecoveryIDR)
        let d6 = gate.admitVideoFrame(isKeyframe: false)
        #expect(d6 == .send)
    }

    @Test("PadLANServer gates live view by trust/permission, maps coordinates, blocks paused input, and releases drag")
    @MainActor
    func serverLiveViewLifecycle() async throws {
        let suite = "fun.yunle.pad.tests.liveview.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingLiveViewExecutor()
        let provider = MockLiveViewProvider(permitted: false)
        var permissionPrompts = 0

        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { work in work() },
            liveViewProvider: provider
        )
        server.onScreenCapturePermissionRequested = { permissionPrompts += 1 }

        // Untrusted session cannot start live view.
        let untrustedID = UUID()
        let untrustedTransport = FakeHostTransport()
        server.registerSession(id: untrustedID, transport: untrustedTransport)
        server.handleIncomingCommand(
            .liveViewStart(requestID: "u-1", config: PadLiveViewConfig(), requestPermissionPrompt: true),
            from: untrustedID
        )
        #expect(untrustedTransport.sentCommands.isEmpty)
        #expect(permissionPrompts == 0)

        // Pair trusted session.
        let trustedID = UUID()
        let trustedTransport = FakeHostTransport(linkInfo: PadLinkInfo(medium: .peerToPeer))
        let trustedClientID = "LIVEVIEW-CLIENT-123456"
        server.registerSession(id: trustedID, transport: trustedTransport)
        server.handleIncomingCommand(
            .hello(clientID: trustedClientID, clientName: "iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()

        // Permission denied without prompt flag does not trigger Mac permission dialog.
        server.handleIncomingCommand(
            .liveViewStart(requestID: "p-1", config: PadLiveViewConfig(), requestPermissionPrompt: false),
            from: trustedID
        )
        #expect(permissionPrompts == 0)
        #expect(trustedTransport.sentCommands.contains {
            if case let .liveViewError(req, _, reason, _) = $0 {
                return req == "p-1" && reason == .permissionDenied
            }
            return false
        })

        // Permission denied WITH prompt flag notifies Mac UI.
        server.handleIncomingCommand(
            .liveViewStart(requestID: "p-2", config: PadLiveViewConfig(), requestPermissionPrompt: true),
            from: trustedID
        )
        #expect(permissionPrompts == 1)

        // Grant permission and start live view.
        provider.setPermitted(true)
        server.handleIncomingCommand(
            .liveViewStart(requestID: "s-1", config: PadLiveViewConfig(), requestPermissionPrompt: false),
            from: trustedID
        )
        let startDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !server.isLiveViewActive && ContinuousClock.now < startDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(server.isLiveViewActive)
        #expect(server.liveViewTargetTitle == "Codex")
        #expect(provider.requestedPeerToPeer == true)

        let offer = trustedTransport.sentCommands.compactMap { cmd -> (String, UInt16)? in
            if case let .liveViewOffer(req, sid, port, _, _) = cmd, req == "s-1" {
                return (sid, port)
            }
            return nil
        }.first
        let (streamID, port) = try #require(offer)
        #expect(port == 49999)

        // Coordinate mapping: globalFrame = (100, 200, 1000, 600).
        server.handleIncomingCommand(
            .liveViewPointer(streamID: streamID, point: PadNormalizedPoint(x: 0.25, y: 0.5), action: .leftClick),
            from: trustedID
        )
        server.handleIncomingCommand(
            .liveViewScroll(streamID: streamID, point: PadNormalizedPoint(x: 0.5, y: 0.25), dx: 0, dy: -24, phase: .changed),
            from: trustedID
        )
        #expect(executor.pointers.count == 1)
        #expect(executor.pointers[0].0 == CGPoint(x: 350, y: 500))
        #expect(executor.pointers[0].1 == .leftClick)
        #expect(executor.pointers[0].2 == "com.openai.codex")
        #expect(executor.pointers[0].3 == 99)
        #expect(executor.scrolls.count == 1)
        #expect(executor.scrolls[0].0 == CGPoint(x: 600, y: 350))
        #expect(executor.scrolls[0].4 == "com.openai.codex")
        #expect(executor.scrolls[0].5 == 99)

        // Hold left drag button.
        server.handleIncomingCommand(
            .liveViewPointer(streamID: streamID, point: PadNormalizedPoint(x: 0.5, y: 0.5), action: .leftDown),
            from: trustedID
        )

        // Paused target blocks pointer and scroll injection.
        let pausedMeta = PadLiveViewMetadata(
            streamID: streamID,
            target: .followFrontmost,
            resolvedTitle: "Codex",
            resolvedBundleID: "com.openai.codex",
            resolvedWindowID: 99,
            resolvedDisplayID: 1,
            sourcePixelWidth: 1280,
            sourcePixelHeight: 800,
            status: .pausedMinimized
        )
        provider.lastSession?.setSnapshot(
            PadLiveViewHostSnapshot(metadata: pausedMeta, globalFrame: CGRect(x: 100, y: 200, width: 1000, height: 600))
        )
        server.handleIncomingCommand(
            .liveViewPointer(streamID: streamID, point: PadNormalizedPoint(x: 0.1, y: 0.1), action: .leftClick),
            from: trustedID
        )
        server.handleIncomingCommand(
            .liveViewScroll(streamID: streamID, point: PadNormalizedPoint(x: 0.1, y: 0.1), dx: 0, dy: 12, phase: .changed),
            from: trustedID
        )
        #expect(executor.pointers.count == 2)
        #expect(executor.scrolls.count == 1)

        // Explicit Mac stop releases held button, notifies client, and tears down session.
        let releasesBefore = executor.releaseCalls
        server.stopLiveView()
        #expect(!server.isLiveViewActive)
        #expect(server.liveViewTargetTitle == nil)
        #expect(provider.lastSession?.stopped == true)
        #expect(executor.releaseCalls > releasesBefore)
        #expect(trustedTransport.sentCommands.contains {
            if case let .liveViewState(meta) = $0 {
                return meta.streamID == streamID && meta.status == .stopped
            }
            return false
        })
    }

    @Test("Pending startup cancellation and reverse-order starts never publish stale offers")
    @MainActor
    func pendingStartCancellationAndGenerationOrdering() async throws {
        let suite = "fun.yunle.pad.tests.liveview.races.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        final class Gate: @unchecked Sendable {
            private let lock = NSLock()
            private var continuations: [String: CheckedContinuation<Void, Never>] = [:]

            func wait(key: String) async {
                await withCheckedContinuation { cont in
                    lock.withLock { continuations[key] = cont }
                }
            }

            func hasWaiter(_ key: String) -> Bool {
                lock.withLock { continuations[key] != nil }
            }

            func release(_ key: String) {
                let cont = lock.withLock { continuations.removeValue(forKey: key) }
                cont?.resume()
            }
        }

        let gate = Gate()
        let executor = RecordingLiveViewExecutor()
        let provider = MockLiveViewProvider(permitted: true)
        provider.onStart = { streamID, config in
            let key: String
            switch config.target {
            case let .application(bid): key = bid
            default: key = "default"
            }
            await gate.wait(key: key)
            return self.makeMockSession(streamID: streamID, title: key, port: key == "new" ? 50002 : 50001)
        }

        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { work in work() },
            liveViewProvider: provider
        )

        let trustedID = UUID()
        let transport = FakeHostTransport()
        server.registerSession(id: trustedID, transport: transport)
        server.handleIncomingCommand(
            .hello(clientID: "RACE-CLIENT-123456", clientName: "iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()

        // 1. Pending startup cancelled by liveViewStop(streamID: nil).
        server.handleIncomingCommand(
            .liveViewStart(requestID: "cancel-me", config: PadLiveViewConfig(target: .application(bundleID: "cancelled")), requestPermissionPrompt: false),
            from: trustedID
        )
        let wait1 = ContinuousClock.now.advanced(by: .seconds(2))
        while !gate.hasWaiter("cancelled") && ContinuousClock.now < wait1 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(gate.hasWaiter("cancelled"))
        server.handleIncomingCommand(.liveViewStop(streamID: nil), from: trustedID)
        gate.release("cancelled")
        try await Task.sleep(for: .milliseconds(40))
        #expect(!server.isLiveViewActive)
        #expect(!transport.sentCommands.contains {
            if case let .liveViewOffer(req, _, _, _, _) = $0 { return req == "cancel-me" }
            return false
        })
        #expect(provider.createdSessions.first?.stopped == true)

        // 2. Reverse-order concurrent starts: "old" finishes AFTER "new" completes.
        server.handleIncomingCommand(
            .liveViewStart(requestID: "req-old", config: PadLiveViewConfig(target: .application(bundleID: "old")), requestPermissionPrompt: false),
            from: trustedID
        )
        let waitOld = ContinuousClock.now.advanced(by: .seconds(2))
        while !gate.hasWaiter("old") && ContinuousClock.now < waitOld {
            try await Task.sleep(for: .milliseconds(5))
        }
        server.handleIncomingCommand(
            .liveViewStart(requestID: "req-new", config: PadLiveViewConfig(target: .application(bundleID: "new")), requestPermissionPrompt: false),
            from: trustedID
        )
        let waitNew = ContinuousClock.now.advanced(by: .seconds(2))
        while !gate.hasWaiter("new") && ContinuousClock.now < waitNew {
            try await Task.sleep(for: .milliseconds(5))
        }
        gate.release("new")
        let waitActive = ContinuousClock.now.advanced(by: .seconds(2))
        while server.liveViewTargetTitle != "new" && ContinuousClock.now < waitActive {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(server.liveViewTargetTitle == "new")

        gate.release("old")
        try await Task.sleep(for: .milliseconds(40))
        #expect(server.liveViewTargetTitle == "new")
        let oldSession = provider.createdSessions.first(where: { $0.currentSnapshot.metadata.resolvedTitle == "old" })
        let newSession = provider.createdSessions.first(where: { $0.currentSnapshot.metadata.resolvedTitle == "new" })
        #expect(oldSession?.stopped == true)
        #expect(newSession?.stopped == false)
        #expect(!transport.sentCommands.contains {
            if case let .liveViewOffer(req, _, _, _, _) = $0 { return req == "req-old" }
            return false
        })
        server.stopLiveView()
    }

    @Test("Real loopback NWListener + LiveViewReceiver handshake, encrypted keyframe delivery, and EOF")
    func loopbackMediaTransportIntegration() async throws {
        let key = LiveViewWire.newKey()
        let wire = LiveViewWire(key: key)
        let streamID = "loopback-stream"
        let listener = try NWListener(using: LiveViewWire.parameters())
        let serverQueue = DispatchQueue(label: "fun.yunle.pad.tests.liveview.loopback")

        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var _value = false
            var value: Bool { lock.withLock { _value } }
            func set(_ v: Bool) { lock.withLock { _value = v } }
        }

        let gotHandshake = Flag()
        let gotFirstFrame = Flag()
        let gotDisconnect = Flag()
        let gotSample = Flag()

        listener.newConnectionHandler = { connection in
            connection.start(queue: serverQueue)
            connection.receive(
                minimumIncompleteLength: LiveViewWire.handshakeLength,
                maximumLength: LiveViewWire.handshakeLength
            ) { data, _, _, error in
                guard error == nil, let data, wire.verifyAuthHandshake(data, streamID: streamID) else {
                    connection.cancel()
                    return
                }
                gotHandshake.set(true)
                let params = LiveViewH264ParameterSets(
                    sps: [Data([0x67, 0x42, 0x00, 0x0A, 0xF8, 0x41, 0xA2])],
                    pps: [Data([0x68, 0xCE, 0x38, 0x80])]
                )
                let configPacket = LiveViewPacket(
                    kind: .h264Config,
                    isKeyframe: true,
                    width: 128,
                    height: 96,
                    sequence: 1,
                    timestampUs: 1000,
                    payload: params.encode()
                )
                let idrPacket = LiveViewPacket(
                    kind: .h264VideoFrame,
                    isKeyframe: true,
                    width: 128,
                    height: 96,
                    sequence: 2,
                    timestampUs: 1000,
                    payload: Data([0x00, 0x00, 0x00, 0x05, 0x65, 0x88, 0x84, 0x00, 0x2F])
                )
                if let f1 = try? wire.encodeFrame(configPacket),
                   let f2 = try? wire.encodeFrame(idrPacket) {
                    connection.send(content: f1 + f2, completion: .contentProcessed { _ in
                        serverQueue.asyncAfter(deadline: .now() + 0.1) {
                            connection.cancel()
                        }
                    })
                }
            }
        }

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = Flag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue, !resumed.value {
                        resumed.set(true)
                        continuation.resume(returning: p)
                    }
                case let .failed(err):
                    if !resumed.value {
                        resumed.set(true)
                        continuation.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.start(queue: serverQueue)
        }
        defer { listener.cancel() }

        let sink = PadLiveViewVideoSink()
        let sinkGen = sink.beginStream()
        sink.setHandler { event in
            if case .sample = event {
                gotSample.set(true)
            }
        }

        let receiver = LiveViewReceiver(
            streamID: streamID,
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port)!,
            key: key,
            sink: sink,
            sinkGeneration: sinkGen,
            establishmentTimeout: 3.0,
            onFirstFrameReady: { gotFirstFrame.set(true) },
            onRequestKeyframe: {},
            onStats: { _ in },
            onDisconnect: { _ in gotDisconnect.set(true) }
        )
        receiver.start()

        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (!gotHandshake.value || !gotFirstFrame.value || !gotSample.value || !gotDisconnect.value) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        receiver.stop()
        #expect(gotHandshake.value)
        #expect(gotSample.value)
        #expect(gotFirstFrame.value)
        #expect(gotDisconnect.value)
    }

    @Test("PadLANServer gates app switcher by trust, sorts/deduplicates apps, enforces icon budget, and activates target")
    @MainActor
    func serverAppSwitcherLifecycle() async throws {
        let suite = "fun.yunle.pad.tests.appswitcher.\(UUID().uuidString)"
        let defaults = makeInMemoryTestDefaults(suite: suite)
        defer { cleanupTestDefaults(defaults, suite: suite) }

        let executor = RecordingLiveViewExecutor()
        let oversizedIcon = Data(repeating: 1, count: 20_000)
        let smallIcon = Data(repeating: 2, count: 2_000)
        let rawApps = [
            PadRunningApp(bundleIdentifier: "com.apple.Safari", name: "Safari", isFrontmost: false, isHidden: false, iconPNG: smallIcon),
            PadRunningApp(bundleIdentifier: "sh.paseo.desktop", name: "Paseo", isFrontmost: false, isHidden: true, iconPNG: oversizedIcon),
            PadRunningApp(bundleIdentifier: "sh.paseo.desktop", name: "Paseo", isFrontmost: false, isHidden: false, iconPNG: smallIcon),
            PadRunningApp(bundleIdentifier: "com.openai.codex", name: "Codex", isFrontmost: true, isHidden: false, iconPNG: smallIcon),
            PadRunningApp(bundleIdentifier: "com.google.Chrome", name: "Chrome", isFrontmost: false, isHidden: false, iconPNG: smallIcon),
            PadRunningApp(bundleIdentifier: "   ", name: "Invalid", isFrontmost: false, isHidden: false, iconPNG: nil),
        ]

        let sorted = PadLANServer.prepareRunningApps(
            rawApps,
            frontmostBundleID: "com.openai.codex",
            recentBundleIDs: ["com.openai.codex", "sh.paseo.desktop"],
            maxApps: 64,
            maxIconBytesPerApp: 16_384,
            maxTotalIconBytes: 4_500
        )
        #expect(sorted.map(\.bundleIdentifier) == [
            "com.openai.codex",
            "sh.paseo.desktop",
            "com.google.Chrome",
            "com.apple.Safari",
        ])
        #expect(sorted[0].isFrontmost)
        #expect(!sorted[1].isHidden)
        #expect(sorted[0].iconPNG?.count == 2_000)
        #expect(sorted[1].iconPNG?.count == 2_000)
        #expect(sorted[2].iconPNG == nil)
        #expect(sorted[3].iconPNG == nil)

        let server = PadLANServer(
            executor: executor,
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { work in work() },
            runningAppsProvider: { rawApps }
        )

        let trustedID = UUID()
        let trustedTransport = FakeHostTransport()
        server.registerSession(id: trustedID, transport: trustedTransport)
        server.handleIncomingCommand(
            .hello(clientID: "apps-owner-123", clientName: "Owner iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: trustedID
        )
        server.approvePendingDevice()

        let rogueID = UUID()
        let rogueTransport = FakeHostTransport()
        server.registerSession(id: rogueID, transport: rogueTransport)
        server.handleIncomingCommand(
            .hello(clientID: "apps-rogue-456", clientName: "Rogue Phone", protocolVersion: PadServiceConstants.protocolVersion),
            from: rogueID
        )
        let probe = UUID()
        server.handleIncomingCommand(.ping(id: probe), from: rogueID)
        #expect(!rogueTransport.sentCommands.contains(.pong(id: probe)))
        server.handleIncomingCommand(.ping(id: probe), from: trustedID)
        #expect(trustedTransport.sentCommands.contains(.pong(id: probe)))
        server.handleIncomingCommand(.runningAppsRequest(requestID: "rogue-req"), from: rogueID)
        server.handleIncomingCommand(.activateApp(bundleIdentifier: "sh.paseo.desktop"), from: rogueID)
        #expect(!rogueTransport.sentCommands.contains {
            if case .runningAppsResponse = $0 { return true }
            return false
        })
        #expect(executor.activatedBundles.isEmpty)

        server.handleIncomingCommand(.runningAppsRequest(requestID: "owner-req"), from: trustedID)
        let responseApps = try #require(trustedTransport.sentCommands.compactMap { cmd -> [PadRunningApp]? in
            if case let .runningAppsResponse(reqID, apps) = cmd, reqID == "owner-req" { return apps }
            return nil
        }.last)
        #expect(responseApps.count == 4)
        #expect(responseApps[0].bundleIdentifier == "com.openai.codex")
        #expect(responseApps.contains { $0.bundleIdentifier == "sh.paseo.desktop" && !$0.isHidden })

        server.handleIncomingCommand(.activateApp(bundleIdentifier: "  sh.paseo.desktop  "), from: trustedID)
        #expect(executor.activatedBundles == ["sh.paseo.desktop"])
    }
}
#endif

#if os(macOS)
@Test @MainActor func codexOpenRequiresPairingAndListedThread() {
    let (defaults, suite) = makeIsolatedDefaults()
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let server = PadLANServer(executor: RecordingExecutor(), defaults: defaults,
                              hostNameProvider: { "Mac" }, observeWorkspace: false)
    let transport = FakeHostTransport(), session = UUID()
    server.registerSession(id: session, transport: transport)
    server.handleIncomingCommand(.hello(clientID: "thread-test", clientName: "Phone",
                                        protocolVersion: PadServiceConstants.protocolVersion), from: session)
    server.approvePendingDevice()
    let request = UUID()
    server.handleIncomingCommand(.codexArchive(request: request, thread: UUID()), from: session)
    #expect(transport.sentCommands.contains {
        if case let .codexArchived(id, message) = $0 { return id == request && message != nil }
        return false
    })
    server.handleIncomingCommand(.codexOpen(request: request, thread: UUID()), from: session)
    #expect(transport.sentCommands.contains {
        if case let .codexOpened(id, message) = $0 { return id == request && message != nil }
        return false
    })
    let stranger = FakeHostTransport(), unpaired = UUID()
    server.registerSession(id: unpaired, transport: stranger)
    server.handleIncomingCommand(.codexList(request: UUID(), more: false), from: unpaired)
    #expect(stranger.isClosed)
    #expect(!stranger.sentCommands.contains { if case .codexPage = $0 { return true }; return false })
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
#endif
