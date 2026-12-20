#if os(macOS)
import CoreGraphics
import Foundation
import Testing
@testable import PadHostCore
@testable import PadProtocol

@MainActor
private final class FakeFocusNavigationProvider: PadFocusNavigationProviding, @unchecked Sendable {
    var startCount = 0
    var stopCount = 0
    var refreshCount = 0
    var jumpCount = 0
    var activateCount = 0
    var appChangeCount = 0
    var movedDirections: [PadFocusDirection] = []
    private var stateHandler: (@MainActor (PadFocusNavState) -> Void)?

    func start(onStateChange: @escaping @MainActor (PadFocusNavState) -> Void) {
        startCount += 1
        stateHandler = onStateChange
        onStateChange(
            PadFocusNavState(
                status: .active,
                appName: "Finder",
                current: PadFocusElementSummary(title: "允许", role: .button, index: 0, totalCount: 3)
            )
        )
    }

    func stop() {
        stopCount += 1
        stateHandler = nil
    }

    func refresh() {
        refreshCount += 1
    }

    func move(_ direction: PadFocusDirection) {
        movedDirections.append(direction)
    }

    func jumpToInput() {
        jumpCount += 1
    }

    func activate() {
        activateCount += 1
    }

    func notifyFrontmostAppChanged() {
        appChangeCount += 1
    }
}

private final class FocusTestTransport: PadHostSessionTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sentCommands: [PadCommand] = []

    var sentCommands: [PadCommand] {
        lock.withLock { _sentCommands }
    }

    func send(_ data: Data, completion: @escaping @Sendable (Error?) -> Void) {
        var buffer = PadFrameBuffer()
        if let commands = try? buffer.append(data) {
            lock.withLock { _sentCommands.append(contentsOf: commands) }
        }
        completion(nil)
    }

    func close() {}
}

private final class FocusTestExecutor: PadCommandExecutor, @unchecked Sendable {
    func execute(_ command: PadCommand) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: true)
    }
}

@Suite("FocusNavigation")
struct FocusNavigationTests {
    @Test("Deduplicates overlapping controls, filters tiny/outside rects, and sorts in reading order")
    func deduplicateAndSort() {
        let window = CGRect(x: 0, y: 0, width: 600, height: 400)
        let raw: [PadFocusCandidate] = [
            PadFocusCandidate(id: "tiny", title: "x", role: .button, frame: CGRect(x: 20, y: 20, width: 4, height: 4)),
            PadFocusCandidate(id: "outside", title: "Offscreen", role: .button, frame: CGRect(x: 800, y: 20, width: 80, height: 32)),
            PadFocusCandidate(id: "row1-right", title: "取消", role: .button, frame: CGRect(x: 220, y: 26, width: 80, height: 32)),
            PadFocusCandidate(id: "dup-generic", title: "控件", role: .other, frame: CGRect(x: 20, y: 20, width: 80, height: 32)),
            PadFocusCandidate(id: "dup-button", title: "确定", role: .button, frame: CGRect(x: 22, y: 21, width: 80, height: 32), isDefaultAction: true),
            PadFocusCandidate(id: "row2", title: "搜索", role: .textInput, frame: CGRect(x: 20, y: 120, width: 300, height: 36)),
        ]

        let result = PadFocusNavigationEngine.deduplicateAndSort(raw, windowBounds: window)
        #expect(result.map(\.id) == ["dup-button", "row1-right", "row2"])
        #expect(PadFocusNavigationEngine.initialSelectionIndex(in: result) == 0)
    }

    @Test("Navigates spatially in four directions and wraps linearly")
    func spatialAndLinearNavigation() {
        let candidates: [PadFocusCandidate] = [
            PadFocusCandidate(id: "tl", title: "TL", role: .button, frame: CGRect(x: 0, y: 0, width: 80, height: 40)),
            PadFocusCandidate(id: "tr", title: "TR", role: .button, frame: CGRect(x: 160, y: 0, width: 80, height: 40)),
            PadFocusCandidate(id: "wide", title: "Wide", role: .textInput, frame: CGRect(x: 0, y: 100, width: 240, height: 44)),
            PadFocusCandidate(id: "bl", title: "BL", role: .button, frame: CGRect(x: 0, y: 200, width: 80, height: 40)),
            PadFocusCandidate(id: "br", title: "BR", role: .button, frame: CGRect(x: 160, y: 200, width: 80, height: 40)),
        ]

        #expect(PadFocusNavigationEngine.nextIndex(from: 0, direction: .right, in: candidates) == 1)
        #expect(PadFocusNavigationEngine.nextIndex(from: 1, direction: .left, in: candidates) == 0)
        #expect(PadFocusNavigationEngine.nextIndex(from: 0, direction: .left, in: candidates) == nil)
        #expect(PadFocusNavigationEngine.nextIndex(from: 0, direction: .down, in: candidates) == 2)
        #expect(PadFocusNavigationEngine.nextIndex(from: 2, direction: .down, in: candidates) == 3)
        #expect(PadFocusNavigationEngine.nextIndex(from: 4, direction: .up, in: candidates) == 2)
        #expect(PadFocusNavigationEngine.nextIndex(from: 4, direction: .next, in: candidates) == 0)
        #expect(PadFocusNavigationEngine.nextIndex(from: 0, direction: .previous, in: candidates) == 4)
    }

    @Test("Jumps to largest composer input and cycles across multiple text inputs")
    func textInputJumpAndCycling() {
        let candidates: [PadFocusCandidate] = [
            PadFocusCandidate(id: "btn", title: "发送", role: .button, frame: CGRect(x: 420, y: 420, width: 60, height: 32)),
            PadFocusCandidate(id: "search", title: "搜索", role: .textInput, frame: CGRect(x: 20, y: 20, width: 180, height: 28)),
            PadFocusCandidate(id: "composer", title: "消息", role: .textInput, frame: CGRect(x: 20, y: 380, width: 380, height: 72)),
        ]

        #expect(PadFocusNavigationEngine.nextTextInputIndex(from: 0, in: candidates) == 2)
        #expect(PadFocusNavigationEngine.nextTextInputIndex(from: 2, in: candidates) == 1)
        #expect(PadFocusNavigationEngine.nextTextInputIndex(from: 1, in: candidates) == 2)
    }

    @Test("Matches previous selection after refresh when control remains nearby")
    func matchPreviousSelection() {
        let previous = PadFocusCandidate(id: "old", title: "允许", role: .button, frame: CGRect(x: 100, y: 200, width: 80, height: 32))
        let refreshed: [PadFocusCandidate] = [
            PadFocusCandidate(id: "a", title: "拒绝", role: .button, frame: CGRect(x: 10, y: 200, width: 80, height: 32), isDefaultAction: true),
            PadFocusCandidate(id: "b", title: "允许", role: .button, frame: CGRect(x: 112, y: 204, width: 80, height: 32)),
        ]
        #expect(PadFocusNavigationEngine.matchPreviousSelection(previous: previous, in: refreshed) == 1)
    }

    @Test("Server advertises focusNavigation, routes authorized commands, and stops on teardown")
    @MainActor
    func serverFocusNavigationLifecycle() {
        let suite = "fun.yunle.pad.focusnav.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let provider = FakeFocusNavigationProvider()
        let server = PadLANServer(
            executor: FocusTestExecutor(),
            defaults: defaults,
            hostNameProvider: { "TestMac" },
            observeWorkspace: false,
            commandScheduler: { $0() },
            focusNavProvider: provider
        )

        let sessionID = UUID()
        let transport = FocusTestTransport()
        server.registerSession(id: sessionID, transport: transport)
        server.handleIncomingCommand(
            .hello(clientID: "focus-owner-123", clientName: "Owner iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            from: sessionID
        )
        server.approvePendingDevice()

        let advertised = transport.sentCommands.contains { command in
            if case let .hostState(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, focusNavigation, _, _) = command {
                return focusNavigation == true
            }
            return false
        }
        #expect(advertised)

        server.handleIncomingCommand(.focusNavStart, from: sessionID)
        #expect(server.isFocusNavActive)
        #expect(server.focusNavCurrentTitle == "按钮 · 允许")
        #expect(provider.startCount == 1)
        #expect(transport.sentCommands.contains {
            if case let .focusNavState(state) = $0 { return state.status == .active && state.current?.title == "允许" }
            return false
        })

        server.handleIncomingCommand(.focusNavMove(direction: .right), from: sessionID)
        server.handleIncomingCommand(.focusNavJumpToInput, from: sessionID)
        server.handleIncomingCommand(.focusNavActivate, from: sessionID)
        server.handleIncomingCommand(.focusNavRefresh, from: sessionID)
        #expect(provider.movedDirections == [.right])
        #expect(provider.jumpCount == 1)
        #expect(provider.activateCount == 1)
        #expect(provider.refreshCount == 1)

        server.stopFocusNavigation()
        #expect(!server.isFocusNavActive)
        #expect(server.focusNavCurrentTitle == nil)
        #expect(provider.stopCount == 1)
        #expect(transport.sentCommands.contains {
            if case let .focusNavState(state) = $0 {
                return state.status == .inactive && state.message != nil
            }
            return false
        })

        server.stop()
        #expect(!server.isFocusNavActive)
    }
}
#endif
