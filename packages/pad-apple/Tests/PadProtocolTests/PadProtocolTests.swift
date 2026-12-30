import Foundation
import Testing
@testable import PadProtocol

@Suite("PadProtocol")
struct PadProtocolTests {
    @Test("Shortcut appearance preserves legacy data, scope and key commands")
    func shortcutAppearance() throws {
        let original = PadShortcut(title: "Test", key: .d, modifiers: .command, appBundleID: "test.app")
        let encoder = JSONEncoder()
        let legacy = try encoder.encode(original)
        #expect(!String(decoding: legacy, as: UTF8.self).contains("iconID"))
        var styled = try JSONDecoder().decode(PadShortcut.self, from: legacy)
        #expect(styled.iconID == nil && styled.colorID == nil)
        styled.iconID = "star.fill"
        styled.colorID = "orange"
        let restored = try JSONDecoder().decode(PadShortcut.self, from: encoder.encode(styled))
        #expect(restored == styled)
        #expect(restored.command(extendedKeys: true) == original.command(extendedKeys: true))
        #expect(restored.applies(toFrontmostBundleID: "test.app"))
        #expect(!restored.applies(toFrontmostBundleID: "other.app"))
    }

    @Test("Round-trips all command cases through length-prefixed JSON framing")
    func commandRoundTrip() throws {
        let samples: [PadCommand] = [
            .motionOffer(port: 12345, key: Data(repeating: 3, count: 32)),
            .motionStart(epoch: 2),
            .motionSync(PadMotionSnapshot(epoch: 2)),
            .hello(clientID: "ABCDEF12-3456-7890-ABCD-EF1234567890", clientName: "云的 iPhone", protocolVersion: PadServiceConstants.protocolVersion),
            .helloAck(accepted: true, status: .authorized, hostName: "MacBook Pro", protocolVersion: PadServiceConstants.protocolVersion, reason: nil),
            .helloAck(accepted: false, status: .pendingApproval, hostName: "MacBook Pro", protocolVersion: PadServiceConstants.protocolVersion, reason: "待授权"),
            .hostState(hostName: "MacBook Pro", appName: "iTerm2", bundleIdentifier: "com.googlecode.iterm2"),
            .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .tab, modifiers: [.shift], emitModifierFlagsChanged: true),
            .keyState(keyCode: .leftShift, modifiers: [.shift], isDown: true),
            .modifierTap(keyCode: .leftShift),
            .sleepDisplay, .sleepMac, .wakeDisplay,
            .mediaKey(.volumeUp),
            .mediaKey(.volumeDown),
            .mediaKey(.mute),
            .pasteText(requestID: "req-1", text: "你好，世界\nHello", pressReturnAfter: true),
            .pasteResult(requestID: "req-1", ok: false, message: "Mac 拒绝"),
            .pointerDelta(dx: 12.5, dy: -4.25),
            .scrollDelta(dx: -3, dy: 18, phase: .changed),
            .mouseClick(button: .left),
            .mouseButton(button: .left, isDown: true),
            .mouseButton(button: .left, isDown: false),
            .approvalRequest(requestID: "ap-1", title: "确认敏感操作", detail: "测试详情", requireBiometric: true),
            .approvalResponse(requestID: "ap-1", approved: true, authenticatedWithBiometrics: true, message: nil),
            .keyTap(keyCode: .leftArrow, modifiers: [.shift], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .rightArrow, modifiers: [.option], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .upArrow, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .downArrow, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .forwardDelete, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .e, modifiers: [.control], emitModifierFlagsChanged: true),
        ]

        var combined = Data()
        for sample in samples {
            combined.append(try PadFrameCodec.encode(sample))
        }

        var buffer = PadFrameBuffer()
        let decoded = try buffer.append(combined)
        #expect(decoded == samples)
    }

    @Test("Reassembles frames split into 1-byte TCP chunks")
    func streamingOneByteChunks() throws {
        let first = PadCommand.keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false)
        let second = PadCommand.modifierTap(keyCode: .leftShift)
        var wire = try PadFrameCodec.encode(first)
        wire.append(try PadFrameCodec.encode(second))

        var buffer = PadFrameBuffer()
        var decoded: [PadCommand] = []
        for byte in wire {
            decoded.append(contentsOf: try buffer.append(Data([byte])))
        }
        #expect(decoded == [first, second])
    }

    @Test("Rejects oversized frame lengths safely")
    func rejectsOversizedFrame() {
        var length = UInt32(PadServiceConstants.maxFrameSize + 1).bigEndian
        var chunk = Data()
        withUnsafeBytes(of: &length) { chunk.append(contentsOf: $0) }

        var buffer = PadFrameBuffer()
        #expect(throws: PadFrameError.frameTooLarge(
            size: PadServiceConstants.maxFrameSize + 1,
            limit: PadServiceConstants.maxFrameSize
        )) {
            _ = try buffer.append(chunk)
        }
    }

    @Test("Default vibe-coding deck includes core voice and coding shortcuts")
    func defaultDeckShortcuts() {
        let deck = PadDeckProfile.vibeCodingDefault
        #expect(deck.count == 12)
        #expect(deck.map(\.id) == [
            "voice-f6", "return", "backspace",
            "tab", "shift-tab", "undo-voice",
            "escape", "bare-shift", "interrupt",
            "select-all", "zoom-in", "zoom-out",
        ])
        #expect(deck.filter(\.repeatable).map(\.id) == ["backspace"])
        #expect(deck.map(\.command) == [
            .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .delete, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false),
            .keyTap(keyCode: .tab, modifiers: [.shift], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .z, modifiers: [.command], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false),
            .modifierTap(keyCode: .leftShift),
            .keyTap(keyCode: .c, modifiers: [.control], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .a, modifiers: [.command], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .equal, modifiers: [.command], emitModifierFlagsChanged: true),
            .keyTap(keyCode: .minus, modifiers: [.command], emitModifierFlagsChanged: true),
        ])
    }

    @Test("Repeatable buttons round-trip and older buttons default to single taps")
    func repeatableCompatibility() throws {
        let button = try #require(PadDeckProfile.vibeCodingDefault.first { $0.id == "backspace" })
        let data = try JSONEncoder().encode(button)
        let decoded = try JSONDecoder().decode(PadDeckButton.self, from: data)
        #expect(decoded == button)

        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "repeatable")
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        let oldButton = try JSONDecoder().decode(PadDeckButton.self, from: legacyData)
        #expect(!oldButton.repeatable)
    }

    @Test("Detects terminal apps and swaps undo button to Ctrl+U clear-line")
    func terminalAwareDeck() {
        #expect(PadDeckProfile.isTerminalApp(name: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty"))
        #expect(PadDeckProfile.isTerminalApp(name: "iTerm2", bundleIdentifier: "com.googlecode.iterm2"))
        #expect(PadDeckProfile.isTerminalApp(name: "Terminal", bundleIdentifier: "com.apple.Terminal"))
        #expect(!PadDeckProfile.isTerminalApp(name: "Google Chrome", bundleIdentifier: "com.google.Chrome"))
        #expect(!PadDeckProfile.isTerminalApp(name: "WeChat", bundleIdentifier: "com.tencent.xinWeChat"))
        #expect(!PadDeckProfile.isTerminalApp(name: "Cursor", bundleIdentifier: "com.todesktop.230313mzl4w4u92"))

        let terminalDeck = PadDeckProfile.deck(forFrontmostAppName: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty")
        #expect(terminalDeck.count == 12)
        #expect(terminalDeck.dropFirst(5).first == PadDeckProfile.terminalClearLineButton)
        #expect(terminalDeck.contains(where: { $0.id == "clear-line" && $0.command == .keyTap(keyCode: .u, modifiers: [.control], emitModifierFlagsChanged: true) }))
        #expect(!terminalDeck.contains(where: { $0.id == "undo-voice" }))

        let guiDeck = PadDeckProfile.deck(forFrontmostAppName: "WeChat", bundleIdentifier: "com.tencent.xinWeChat")
        #expect(guiDeck.contains(where: { $0.id == "undo-voice" && $0.command == .keyTap(keyCode: .z, modifiers: [.command], emitModifierFlagsChanged: true) }))
        #expect(!guiDeck.contains(where: { $0.id == "clear-line" }))
    }

    @Test("Derives deterministic 6-char device pairing codes")
    func deviceShortCode() {
        #expect(PadDeviceIdentity.shortCode(for: "ab12cd34-5678-90ef") == "AB12CD")
        #expect(PadDeviceIdentity.shortCode(for: "a9") == "A90000")
        #expect(PadDeviceIdentity.shortCode(for: "---") == "000000")
    }
}

@Test func motionCapabilityIsOptionalForLegacyPeers() throws {
    enum Legacy: Codable, Equatable {
        case hello(clientID: String, clientName: String, protocolVersion: Int)
    }
    let legacy = Legacy.hello(clientID: "phone", clientName: "Phone", protocolVersion: 1)
    let modern = PadCommand.hello(clientID: "phone", clientName: "Phone", protocolVersion: 1, motionV1: true)
    let oldData = try JSONEncoder().encode(legacy)
    let newData = try JSONEncoder().encode(modern)
    #expect(try JSONDecoder().decode(Legacy.self, from: newData) == legacy)
    #expect(try JSONDecoder().decode(PadCommand.self, from: oldData) ==
        .hello(clientID: "phone", clientName: "Phone", protocolVersion: 1))
}

@Test func voiceMetadataIsOptionalAndIgnoredByOlderClients() throws {
    enum Legacy: Codable, Equatable {
        case hostState(hostName: String, appName: String, voiceInputActive: Bool?)
    }
    let legacy = Legacy.hostState(hostName: "Mac", appName: "Finder", voiceInputActive: true)
    let modern = PadCommand.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil,
        voiceInputActive: true, voiceInput: .init(name: "豆包输入法", shortcut: "右⌥", iconPNG: Data([1, 2, 3])))
    let data = try JSONEncoder().encode(modern)
    #expect(try JSONDecoder().decode(Legacy.self, from: data) == legacy)
    #expect(try PadFrameCodec.decodePayload(data) == modern)
    #expect(try PadFrameCodec.decodePayload(JSONEncoder().encode(legacy)) ==
        .hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil, voiceInputActive: true))
    #expect(PadCommand.voiceTrigger == .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false))
}

@Test func clipboardShortcutsAndLegacyHostState() throws {
    #expect(PadDeckProfile.copy.command == .keyTap(keyCode: .c, modifiers: [.command], emitModifierFlagsChanged: true))
    #expect(PadDeckProfile.paste.command == .keyTap(keyCode: .v, modifiers: [.command], emitModifierFlagsChanged: true))
    let legacy = Data(#"{"hostState":{"hostName":"Mac","appName":"Finder"}}"#.utf8)
    #expect(try PadFrameCodec.decodePayload(legacy) == .hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil))
    let icon = PadCommand.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil, iconPNG: Data([1, 2]))
    var buffer = PadFrameBuffer()
    let decoded = try buffer.append(PadFrameCodec.encode(icon))
    #expect(decoded == [icon])
    let withMedia = PadCommand.hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: nil, extendedKeys: true, mediaKeys: true)
    let mediaDecoded = try buffer.append(PadFrameCodec.encode(withMedia))
    #expect(mediaDecoded == [withMedia])
    if case let .hostState(_, _, _, _, _, mediaKeys, imagePaste, screenCapture, liveView, _, _, _, appSwitcher, _, _, _, _, _, _, _, _, _, _, _, _) = try PadFrameCodec.decodePayload(legacy) {
        #expect(mediaKeys == nil)
        #expect(imagePaste == nil)
        #expect(screenCapture == nil)
        #expect(liveView == nil)
        #expect(appSwitcher == nil)
    } else {
        Issue.record("Expected legacy hostState payload")
    }
}

@Test func queueKeyKeepsPlainReturnAndModifiersSeparate() {
    #expect(PadQueueShortcut.enter.command == .keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false))
    #expect(PadQueueShortcut.shiftEnter.command == .keyTap(keyCode: .returnKey, modifiers: [.shift], emitModifierFlagsChanged: true))
    #expect(PadQueueShortcut.commandEnter.command == .keyTap(keyCode: .returnKey, modifiers: [.command], emitModifierFlagsChanged: true))
    #expect(PadQueueShortcut.tab.command == .keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false))
}

@Test func returnMenuNeverDuplicatesTapOrPreferredShortcut() {
    for key in PadQueueShortcut.allCases {
        let choices = key.longPressChoices
        #expect(!choices.contains(.enter))
        #expect(Set(choices).count == choices.count)
        #expect(choices.first == (key == .enter ? .shiftEnter : key))
        #expect(choices.count == (key == .tab ? 5 : 4))
    }
}

@Test func customReturnAlternatives() {
    for primary in PadQueueShortcut.allCases {
        for pinned in PadQueueShortcut.allCases {
            let choices = primary.alternatives(pinned: pinned)
            #expect(!choices.contains(primary))
            #expect(Set(choices).count == choices.count)
            #expect(primary == .enter || choices.contains(.enter))
        }
    }
}

@Test func programmableShortcuts() throws {
    var shortcut = PadShortcut(title: "Skydive", key: .d, modifiers: .command)
    #expect(shortcut.legend == "⌘D")
    #expect(shortcut.command(extendedKeys: false) == nil)
    #expect(PadKeyCode.d.rawValue == 2)
    #expect(shortcut.command(extendedKeys: true) == .keyTap(keyCode: .d, modifiers: .command, emitModifierFlagsChanged: true))
    #expect(try JSONDecoder().decode(PadShortcut.self, from: JSONEncoder().encode(shortcut)) == shortcut)
    #expect(PadShortcut.legends.count == PadShortcut.keys.count)
    for key in PadShortcut.keys {
        shortcut.key = key
        #expect(shortcut.command(extendedKeys: true) != nil)
    }
    shortcut.key = .tab
    shortcut.modifiers = [.control, .shift]
    #expect(shortcut.legend == "⌃⇧Tab")
    #expect(shortcut.command(extendedKeys: false) != nil)
    shortcut.modifiers = []
    #expect(!shortcut.isValid)
    shortcut.modifiers = .command
    shortcut.key = .leftShift
    #expect(!shortcut.isValid)
}

@Test("A maximum-size image fits one frame even with slash-heavy Base64")
func imageFrameLimit() throws {
    let data = Data(repeating: 255, count: PadServiceConstants.maxImageBytes)
    let frame = try PadFrameCodec.encode(.pasteImage(requestID: UUID().uuidString, data: data, targetBundleID: "app"))
    #expect(frame.count <= PadServiceConstants.maxFrameSize + 4)
}

@Test("Screen capture commands round-trip and stay within max frame size")
func screenCaptureProtocolRoundTrip() throws {
    let displays = [
        PadCaptureDisplay(id: 1, name: "Built-in Retina Display", pixelWidth: 3024, pixelHeight: 1964, isPrimary: true),
        PadCaptureDisplay(id: 2, name: "LG TV", pixelWidth: 3840, pixelHeight: 2160, isPrimary: false),
    ]
    let windows = (0..<PadServiceConstants.maxCaptureWindows).map { idx in
        PadCaptureWindow(
            title: "Window \(idx)",
            frame: PadNormalizedRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4)
        )
    }
    let annotation = PadCaptureAnnotation(
        points: [PadNormalizedPoint(x: 0.2, y: 0.2), PadNormalizedPoint(x: 0.5, y: 0.5)],
        color: .red,
        lineWidthFraction: 0.008
    )
    let maxPreview = Data(repeating: 255, count: PadServiceConstants.maxCapturePreviewBytes)
    let commands: [PadCommand] = [
        .hostState(hostName: "Mac", appName: "Codex", bundleIdentifier: "com.openai.codex", screenCapture: true),
        .screenCaptureRequest(requestID: "r1", displayID: 2, requestPermissionPrompt: true),
        .screenCaptureFrame(
            requestID: "r1",
            captureID: "c1",
            displayID: 1,
            displays: displays,
            pixelWidth: 3024,
            pixelHeight: 1964,
            windows: windows,
            previewJPEG: maxPreview
        ),
        .screenCaptureError(requestID: "r2", reason: .permissionDenied, message: "denied"),
        .screenCaptureCommit(
            requestID: "r3",
            captureID: "c1",
            cropRect: PadNormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6),
            annotations: [annotation],
            action: .pasteToFrontmostApp,
            targetBundleID: "com.openai.codex"
        ),
        .screenCaptureCommitResult(requestID: "r3", ok: true, message: nil, extractedText: "hello", exportedImage: Data([1, 2, 3])),
        .screenCaptureCancel(captureID: "c1"),
    ]

    for command in commands {
        let frame = try PadFrameCodec.encode(command)
        #expect(frame.count <= PadServiceConstants.maxFrameSize + 4)
        var buffer = PadFrameBuffer()
        let decoded = try buffer.append(frame)
        #expect(decoded == [command])
    }

    let invalid = PadNormalizedRect(x: 0.9, y: 0.9, width: 0.2, height: 0.2)
    #expect(!invalid.isValid)
    let clamped = invalid.clamped()
    #expect(clamped.maxX <= 1.0 && clamped.maxY <= 1.0)
    #expect(PadNormalizedRect.full.isValid)
    #expect(!PadNormalizedRect(x: .nan, y: 0, width: 0.5, height: 0.5).isValid)
}

@Test("PadShortcut legacy JSON defaults to global and scoped shortcuts match case-insensitively")
func scopedShortcutsCompatibilityAndMatching() throws {
    let legacyJSON = Data(#"{"id":"D9748F7E-96C0-4F38-92FF-C907258A92EB","title":"Skydive","key":2,"modifiers":1}"#.utf8)
    let legacy = try JSONDecoder().decode(PadShortcut.self, from: legacyJSON)
    #expect(legacy.isGlobal)
    #expect(legacy.appBundleID == nil)
    #expect(legacy.appName == nil)
    #expect(legacy.scopeLabel == "全部应用")
    #expect(legacy.applies(toFrontmostBundleID: nil))
    #expect(legacy.applies(toFrontmostBundleID: "com.google.antigravity"))

    let scoped = PadShortcut(
        title: "归档会话",
        key: .a,
        modifiers: [.command, .option],
        appBundleID: "  com.google.Antigravity  ",
        appName: "  Antigravity  "
    )
    #expect(!scoped.isGlobal)
    #expect(scoped.appBundleID == "com.google.Antigravity")
    #expect(scoped.normalizedBundleID == "com.google.antigravity")
    #expect(scoped.appName == "Antigravity")
    #expect(scoped.scopeLabel == "Antigravity")
    #expect(scoped.applies(toFrontmostBundleID: "COM.GOOGLE.ANTIGRAVITY"))
    #expect(scoped.applies(toFrontmostBundleID: " com.google.antigravity "))
    #expect(!scoped.applies(toFrontmostBundleID: "com.openai.codex"))
    #expect(!scoped.applies(toFrontmostBundleID: nil))

    let decoded = try JSONDecoder().decode(PadShortcut.self, from: JSONEncoder().encode(scoped))
    #expect(decoded == scoped)

    let trimmedEmpty = PadShortcut(title: "Empty", key: .d, modifiers: .command, appBundleID: "   ", appName: "Ignored")
    #expect(trimmedEmpty.isGlobal)
    #expect(trimmedEmpty.appName == nil)
}

@Test("PadAppProfile resolves Antigravity, Codex, Terminal, and standard profiles cleanly")
func appProfileResolutionAndFiltering() {
    let antigravity = PadAppProfile.resolve(frontmostAppName: "Antigravity", bundleIdentifier: "com.google.antigravity")
    #expect(antigravity.kind == .antigravity)
    #expect(!antigravity.isTerminal)
    #expect(antigravity.statusHint == nil)
    #expect(antigravity.stripShortcuts.map(\.id) == ["prev-chat", "next-chat", "new-chat", "search-chat", "archive-chat"])
    #expect(antigravity.stripShortcuts.map(\.legend) == ["⌥↑", "⌥↓", "⌘N", "⌘K", "⌥⌘A"])
    #expect(antigravity.stripShortcuts.last?.sensitive == true)
    #expect(antigravity.stripShortcuts.allSatisfy { $0.command(extendedKeys: true) != nil })
    let agLegacyIDs = antigravity.stripShortcuts.filter { $0.command(extendedKeys: false) != nil }.map(\.id)
    #expect(agLegacyIDs == ["prev-chat", "next-chat", "archive-chat"])

    let antigravitySub = PadAppProfile.resolve(frontmostAppName: "Helper", bundleIdentifier: "com.google.antigravity.dev")
    #expect(antigravitySub.kind == .antigravity)

    let antigravityNameFallback = PadAppProfile.resolve(frontmostAppName: "Antigravity", bundleIdentifier: nil)
    #expect(antigravityNameFallback.kind == .antigravity)

    let codex = PadAppProfile.resolve(frontmostAppName: "Codex", bundleIdentifier: "com.openai.codex")
    #expect(codex.kind == .codex)
    #expect(codex.stripShortcuts.map(\.id) == ["prev-chat", "next-chat", "new-chat", "recent-chat", "history-back", "history-forward", "attention-chat", "search-chat"])
    #expect(codex.stripShortcuts.map(\.title) == ["上一标签", "下一标签", "新建会话", "最近会话", "后退", "前进", "待处理会话", "搜索会话"])
    #expect(codex.stripShortcuts.map(\.legend) == ["⌃⇧Tab", "⌃Tab", "⌘N", "⌥⌘2", "⌘[", "⌘]", "⌥⌘A", "⌘K"])
    #expect(codex.stripShortcuts.allSatisfy { $0.command(extendedKeys: true) != nil })
    let codexLegacyIDs = codex.stripShortcuts.filter { $0.command(extendedKeys: false) != nil }.map(\.id)
    #expect(codexLegacyIDs == ["prev-chat", "next-chat", "attention-chat"])

    let codexNameFallback = PadAppProfile.resolve(frontmostAppName: "Codex", bundleIdentifier: " ")
    #expect(codexNameFallback.kind == .codex)

    let ghostty = PadAppProfile.resolve(frontmostAppName: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty")
    #expect(ghostty.kind == .terminal)
    #expect(ghostty.isTerminal)
    #expect(ghostty.statusHint == "终端模式")
    #expect(ghostty.deck.contains(where: { $0.id == "clear-line" }))

    let terminal = PadAppProfile.resolve(frontmostAppName: "Terminal", bundleIdentifier: "com.apple.Terminal")
    #expect(terminal.kind == .terminal)

    for (name, id) in [("Google Chrome", "com.google.Chrome"), ("WeChat", "com.tencent.xinWeChat"), (nil, nil)] {
        let profile = PadAppProfile.resolve(frontmostAppName: name, bundleIdentifier: id)
        #expect(profile.kind == .standard)
        #expect(profile.stripShortcuts.map(\.title) == ["上一标签", "下一标签"])
        #expect(!profile.isTerminal)
    }

    let global = PadShortcut(title: "Global", key: .d, modifiers: .command)
    let forAG = PadShortcut(title: "AG Only", key: .p, modifiers: [.command, .option], appBundleID: "com.google.antigravity", appName: "Antigravity")
    let forCodex = PadShortcut(title: "Codex Only", key: .k, modifiers: .command, appBundleID: "com.openai.codex", appName: "Codex")
    let invalid = PadShortcut(title: "   ", key: .a, modifiers: .command)

    let agMatches = PadAppProfile.matchingShortcuts([global, forAG, forCodex, invalid], frontmostBundleID: "com.google.antigravity")
    #expect(agMatches.map(\.title) == ["Global", "AG Only"])

    let codexMatches = PadAppProfile.matchingShortcuts([global, forAG, forCodex, invalid], frontmostBundleID: "com.openai.codex")
    #expect(codexMatches.map(\.title) == ["Global", "Codex Only"])

    let nilMatches = PadAppProfile.matchingShortcuts([global, forAG, forCodex, invalid], frontmostBundleID: nil)
    #expect(nilMatches.map(\.title) == ["Global"])
}

@Test("Shared deck buttons and long-press secondary action mappings")
func secondaryDeckActions() {
    #expect(PadDeckProfile.cut.command == .keyTap(keyCode: .x, modifiers: [.command], emitModifierFlagsChanged: true))
    #expect(PadDeckProfile.cut.style == .destructive)
    #expect(PadDeckProfile.redo.command == .keyTap(keyCode: .z, modifiers: [.command, .shift], emitModifierFlagsChanged: true))
    #expect(PadDeckProfile.closeTab.command == .keyTap(keyCode: .w, modifiers: [.command], emitModifierFlagsChanged: true))
    #expect(PadDeckProfile.closeTab.style == .destructive)

    #expect(PadDeckProfile.secondaryActions(for: "copy").map(\.id) == ["paste", "cut"])
    #expect(PadDeckProfile.secondaryActions(for: "undo-voice").map(\.id) == ["redo"])
    #expect(PadDeckProfile.secondaryActions(for: "escape").map(\.id) == ["interrupt"])
    #expect(PadDeckProfile.secondaryActions(for: "interrupt").map(\.id) == ["escape"])
    #expect(PadDeckProfile.secondaryActions(for: "tab").isEmpty)
    let options = PadDeckProfile.secondaryActions(for: "escape", target: "example.app")
    #expect(options.map(\.id) == ["smart-cancel", "interrupt"])
    #expect(options.first?.command == .smartAction(.cancel, target: "example.app"))
    #expect(PadDeckProfile.escape.command == .keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false))
}

@Test("Live view protocol types, sanitization, and legacy hostState compatibility")
func liveViewProtocolRoundTrip() throws {
    let rawConfig = PadLiveViewConfig(
        target: .window(windowID: 42, bundleID: "com.openai.codex"),
        quality: .sharp,
        maxPixelWidth: 9999,
        maxPixelHeight: 101,
        maxFPS: 120,
        showsCursor: true
    )
    let sanitized = rawConfig.sanitized()
    #expect(sanitized.maxPixelWidth == PadLiveViewLimits.maxDimension)
    #expect(sanitized.maxPixelHeight == PadLiveViewLimits.minDimension)
    #expect(sanitized.maxPixelWidth % 2 == 0)
    #expect(sanitized.maxPixelHeight % 2 == 0)
    #expect(sanitized.maxFPS == PadLiveViewLimits.maxFPS)

    var targetItem = PadLiveViewTargetItem(
        id: "win:42",
        target: .window(windowID: 42, bundleID: "com.openai.codex"),
        title: "Codex",
        subtitle: "YunPad",
        bundleID: "com.openai.codex",
        windowID: 42,
        displayID: nil,
        isFrontmost: true,
        isMinimized: false
    )
    let legacyTarget = try JSONEncoder().encode(targetItem)
    #expect(try JSONDecoder().decode(PadLiveViewTargetItem.self, from: legacyTarget).iconPNG == nil)
    targetItem.iconPNG = Data(repeating: 255, count: PadLiveViewLimits.maxTargetIconBytes)
    let fullList = Array(repeating: targetItem, count: PadLiveViewLimits.maxTargets)
    _ = try PadFrameCodec.encode(.liveViewTargetsResponse(requestID: "full", targets: fullList))

    let metadata = PadLiveViewMetadata(
        streamID: "stream-1",
        target: .followFrontmost,
        resolvedTitle: "Codex",
        resolvedBundleID: "com.openai.codex",
        resolvedWindowID: 42,
        resolvedDisplayID: 1,
        sourcePixelWidth: 1280,
        sourcePixelHeight: 800,
        status: .streaming,
        statusMessage: nil
    )

    let samples: [PadCommand] = [
        .hostState(hostName: "Mac", appName: "Codex", bundleIdentifier: "com.openai.codex", liveView: true),
        .liveViewTargetsRequest(requestID: "lv-targets-1"),
        .liveViewTargetsResponse(requestID: "lv-targets-1", targets: [targetItem]),
        .liveViewStart(requestID: "lv-start-1", config: sanitized, requestPermissionPrompt: true),
        .liveViewOffer(requestID: "lv-start-1", streamID: "stream-1", port: 54321, key: Data(repeating: 7, count: 32), metadata: metadata),
        .liveViewUpdate(streamID: "stream-1", config: sanitized),
        .liveViewState(metadata: metadata),
        .liveViewError(requestID: "lv-start-1", streamID: "stream-1", reason: .permissionDenied, message: "denied"),
        .liveViewStop(streamID: "stream-1"),
        .liveViewRequestKeyframe(streamID: "stream-1"),
        .liveViewPointer(streamID: "stream-1", point: PadNormalizedPoint(x: 0.25, y: 0.75), action: .doubleClick),
        .liveViewScroll(streamID: "stream-1", point: PadNormalizedPoint(x: 0.5, y: 0.5), dx: -4, dy: 12, phase: .changed),
        .liveViewActivateTarget(streamID: "stream-1"),
    ]

    var combined = Data()
    for sample in samples {
        combined.append(try PadFrameCodec.encode(sample))
    }
    var buffer = PadFrameBuffer()
    let decoded = try buffer.append(combined)
    #expect(decoded == samples)

    // Verify legacy hostState without liveView still decodes cleanly with nil.
    let legacyJSON = """
    {"hostState":{"hostName":"OldMac","appName":"Finder","bundleIdentifier":"com.apple.finder"}}
    """
    let legacyCommand = try JSONDecoder().decode(PadCommand.self, from: Data(legacyJSON.utf8))
    if case let .hostState(hostName, appName, bundleID, _, _, _, _, _, liveView, _, _, _, appSwitcher, _, _, _, _, _, _, _, _, _, _, _, _) = legacyCommand {
        #expect(hostName == "OldMac")
        #expect(appName == "Finder")
        #expect(bundleID == "com.apple.finder")
        #expect(liveView == nil)
        #expect(appSwitcher == nil)
    } else {
        Issue.record("Expected legacy hostState")
    }
}

@Test("Extended key capability gate disables Cut on legacy hosts while keeping standard chords")
func deckButtonExtendedKeySupport() {
    #expect(!PadDeckProfile.isSupported(PadDeckProfile.cut, extendedKeys: false))
    #expect(PadDeckProfile.isSupported(PadDeckProfile.cut, extendedKeys: true))
    #expect(PadDeckProfile.isSupported(PadDeckProfile.paste, extendedKeys: false))
    #expect(PadDeckProfile.isSupported(PadDeckProfile.redo, extendedKeys: false))
    #expect(PadDeckProfile.isSupported(PadDeckProfile.closeTab, extendedKeys: false))
}

@Test func codexChatPresetsMatchNumberAndScope() {
    let recent = PadAppProfile.codexRecentPresets
    #expect(recent.map(\.legend) == (1...6).map { "⌥⌘\($0)" })
    #expect(recent.allSatisfy { $0.command(extendedKeys: true) != nil })
    let presets = PadAppProfile.codexChatPresets
    #expect(presets.map(\.legend) == (1...9).map { "⌘\($0)" })
    #expect(presets.map(\.title) == (1...9).map { "会话 \($0)" })
    #expect(presets.allSatisfy { $0.command(extendedKeys: true) != nil && $0.command(extendedKeys: false) == nil })
    #expect(PadAppProfile.matchingShortcuts(presets, frontmostBundleID: "com.openai.codex") == presets)
    #expect(PadAppProfile.matchingShortcuts(presets, frontmostBundleID: "com.apple.Terminal").isEmpty)
}

@Test("App switcher commands and PadRunningApp round-trip cleanly with legacy compatibility")
func appSwitcherProtocolRoundTrip() throws {
    let apps = [
        PadRunningApp(
            bundleIdentifier: "sh.paseo.desktop",
            name: "Paseo",
            isFrontmost: false,
            isHidden: false,
            iconPNG: Data([0x89, 0x50, 0x4E, 0x47])
        ),
        PadRunningApp(
            bundleIdentifier: "com.openai.codex",
            name: "Codex",
            isFrontmost: true,
            isHidden: false,
            iconPNG: nil
        ),
    ]
    let samples: [PadCommand] = [
        .hostState(hostName: "Mac", appName: "Codex", bundleIdentifier: "com.openai.codex", appSwitcher: true),
        .runningAppsRequest(requestID: "apps-req-1"),
        .runningAppsResponse(requestID: "apps-req-1", apps: apps),
        .activateApp(bundleIdentifier: "sh.paseo.desktop"),
    ]

    var combined = Data()
    for sample in samples {
        combined.append(try PadFrameCodec.encode(sample))
    }
    var buffer = PadFrameBuffer()
    let decoded = try buffer.append(combined)
    #expect(decoded == samples)
    #expect(apps[0].id == "sh.paseo.desktop")
    #expect(samples[1].summary == "runningAppsRequest")
    #expect(samples[2].summary == "runningAppsResponse(2)")
    #expect(samples[3].summary == "activateApp(sh.paseo.desktop)")

    let legacyJSON = #"{"hostState":{"hostName":"OldMac","appName":"Finder"}}"#
    let legacy = try JSONDecoder().decode(PadCommand.self, from: Data(legacyJSON.utf8))
    if case let .hostState(_, _, _, _, _, _, _, _, _, _, _, _, appSwitcher, _, _, _, _, _, _, _, _, _, _, _, _) = legacy {
        #expect(appSwitcher == nil)
    } else {
        Issue.record("Expected legacy hostState")
    }
}

@Test func codexThreadFramesRoundTrip() throws {
    let row = PadCodexThread(id: UUID(), projectID: UUID(), project: "Workspace", title: "Title", updatedAt: Date(timeIntervalSince1970: 123))
    let commands: [PadCommand] = [
        .codexSelectionRequest(request: UUID()),
        .codexSelection(request: UUID(), thread: row),
        .codexSelection(request: UUID(), thread: nil),
        .codexList(request: UUID(), more: true),
        .codexList(request: UUID(), more: false, project: UUID()),
        .codexPage(request: UUID(), threads: [row], hasMore: false, error: nil),
        .codexArchive(request: UUID(), thread: row.id),
        .codexArchived(request: UUID(), error: nil),
        .codexOpen(request: UUID(), thread: row.id),
        .codexOpened(request: UUID(), error: "failed")
    ]
    for command in commands {
        let data = try PadFrameCodec.encode(command)
        #expect(try PadFrameCodec.decodePayload(Data(data.dropFirst(4))) == command)
    }
}

@Test("Focus navigation commands and legacy hostState compatibility")
func focusNavigationProtocolRoundTrip() throws {
    let activeState = PadFocusNavState(
        status: .active,
        appName: "Finder",
        current: PadFocusElementSummary(title: "允许", role: .button, index: 1, totalCount: 6, isEnabled: true),
        boundaryHit: true
    )
    let samples: [PadCommand] = [
        .hostState(hostName: "Mac", appName: "Finder", bundleIdentifier: "com.apple.finder", focusNavigation: true),
        .focusNavStart,
        .focusNavStop,
        .focusNavRefresh,
        .focusNavMove(direction: .up),
        .focusNavMove(direction: .down),
        .focusNavMove(direction: .left),
        .focusNavMove(direction: .right),
        .focusNavMove(direction: .next),
        .focusNavMove(direction: .previous),
        .focusNavJumpToInput,
        .focusNavActivate,
        .focusNavState(activeState),
        .focusNavState(.inactive),
    ]

    var combined = Data()
    for sample in samples {
        combined.append(try PadFrameCodec.encode(sample))
    }
    var buffer = PadFrameBuffer()
    let decoded = try buffer.append(combined)
    #expect(decoded == samples)
    #expect(samples[1].summary == "focusNavStart")
    #expect(samples[4].summary == "focusNavMove(up)")
    #expect(samples[12].summary == "focusNavState(active)")

    let legacyJSON = #"{"hostState":{"hostName":"OldMac","appName":"Finder"}}"#
    let legacy = try JSONDecoder().decode(PadCommand.self, from: Data(legacyJSON.utf8))
    if case let .hostState(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, focusNavigation, _, _, _, _, _, _, _, _) = legacy {
        #expect(focusNavigation == nil)
    } else {
        Issue.record("Expected legacy hostState")
    }
}

@Test("Action palette, semantic color tokens, visuals, and catalog resolve consistently")
func actionAppearanceAndCatalog() {
    #expect(PadActionPalette.storageKey == "yunpad.actionPalette")
    #expect(PadActionPalette.allCases.map(\.title) == ["多彩", "单色", "极简"])

    #expect(PadActionColorToken.from(colorID: "teal") == .teal)
    #expect(PadActionColorToken.from(colorID: "#185EF0") == .hex(0x185EF0))
    #expect(PadActionColorToken.from(colorID: "not-a-color") == .indigo)
    #expect(PadActionColorToken.from(colorID: nil) == .indigo)

    #expect(PadActionColorToken.categoryColor(for: "interrupt") == .red)
    #expect(PadActionColorToken.categoryColor(for: "undo-voice") == .teal)
    #expect(PadActionColorToken.categoryColor(for: "tab") == .indigo)
    #expect(PadActionColorToken.categoryColor(for: "find") == .orange)
    #expect(PadActionColorToken.categoryColor(for: "voice-f6") == .accent)

    #expect(PadActionColorToken.teal.resolved(for: .colorful) == .teal)
    #expect(PadActionColorToken.teal.resolved(for: .monochrome) == .accent)
    #expect(PadActionColorToken.teal.resolved(for: .minimal) == .primary)

    #expect(PadActionVisuals.stripSymbol(for: "new-chat") == "square.and.pencil")
    #expect(PadActionVisuals.stripColor(for: "archive-chat") == .orange)
    #expect(PadActionVisuals.stripColor(for: "smart-confirm") == .accent)
    #expect(PadActionVisuals.stripColor(for: "custom-1", customColorID: "#FF5500") == .hex(0xFF5500))
    #expect(PadActionVisuals.validSymbol("   ") == "command")
    #expect(PadActionVisuals.validSymbol("star.fill") == "star.fill")
    #expect(PadActionVisuals.presetSymbols.count == 24)
    #expect(PadActionVisuals.keyLegend(for: PadDeckButton(id: "tab", title: "Tab", subtitle: "补全", systemImage: "arrow.right.to.line", command: .keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false))) == "⇥ Tab")
    #expect(PadActionVisuals.keyLegend(for: PadDeckButton(id: "shift-tab", title: "Shift+Tab", subtitle: "切模式", systemImage: "arrow.left.to.line", command: .keyTap(keyCode: .tab, modifiers: [.shift], emitModifierFlagsChanged: true))) == "⇧⇥")

    let globalShortcut = PadShortcut(
        title: "Build",
        key: .b,
        modifiers: .command,
        iconID: "hammer",
        colorID: "green"
    )
    let codexShortcut = PadShortcut(
        title: "CodexOnly",
        key: .j,
        modifiers: .command,
        appBundleID: PadAppProfile.codexBundleID,
        appName: "Codex"
    )

    let standardItems = PadActionCatalog.mainPanel(
        profile: .standard,
        extendedKeys: true,
        bundleID: "com.apple.Finder",
        shortcuts: [globalShortcut, codexShortcut]
    )
    #expect(standardItems.contains { $0.id == "undo-voice" && $0.button.id == "undo-voice" })
    #expect(standardItems.contains { $0.id == "custom-\(globalShortcut.id.uuidString)" && $0.colorToken == .green })
    #expect(!standardItems.contains { $0.id == "custom-\(codexShortcut.id.uuidString)" })

    let terminalItems = PadActionCatalog.mainPanel(
        profile: .terminal,
        extendedKeys: true,
        bundleID: "com.apple.Terminal",
        shortcuts: [globalShortcut, codexShortcut]
    )
    #expect(terminalItems.contains { $0.id == "undo-voice" && $0.button.id == "clear-line" })
    #expect(terminalItems.contains { $0.id == "escape" && $0.button.id == "interrupt" })

    let codexItems = PadActionCatalog.mainPanel(
        profile: .codex,
        extendedKeys: true,
        bundleID: PadAppProfile.codexBundleID,
        shortcuts: [globalShortcut, codexShortcut]
    )
    #expect(codexItems.contains { $0.id == "custom-\(codexShortcut.id.uuidString)" })
    #expect(codexItems.contains { $0.id == PadStripItem.focusButton.id })
    #expect(standardItems.contains { $0.id == "zoom-in" })
    #expect(standardItems.contains { $0.id == "zoom-out" })
    #expect(PadQueueShortcut.enter.displayName == "回车")
    #expect(PadQueueShortcut.shiftEnter.displayName == "Shift + 回车")
}

@Test func installationIdentityIsOptionalAcrossHandshakeVersions() throws {
    enum Legacy: Codable, Equatable {
        case helloAck(accepted: Bool, status: PadHandshakeStatus, hostName: String,
                      protocolVersion: Int, reason: String?, ephemeralPublicKey: Data?, challenge: Data?)
    }
    let version = PadServiceConstants.protocolVersion
    let legacy = Legacy.helloAck(accepted: true, status: .authorized, hostName: "Mac",
                                 protocolVersion: version, reason: nil, ephemeralPublicKey: nil, challenge: nil)
    let current = PadCommand.helloAck(accepted: true, status: .authorized, hostName: "Mac",
                                      protocolVersion: version, reason: nil, hostID: UUID())
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(Legacy.self, from: encoder.encode(current)) == legacy)
    #expect(try decoder.decode(PadCommand.self, from: encoder.encode(legacy)) ==
        .helloAck(accepted: true, status: .authorized, hostName: "Mac", protocolVersion: version, reason: nil))
}

@Test func adaptsShortcutLegendsForWindowsHosts() {
    #expect(PadActionVisuals.isWindowsBundleID("win:code.exe"))
    #expect(PadActionVisuals.isWindowsBundleID("windows.desktop"))
    #expect(!PadActionVisuals.isWindowsBundleID("com.openai.codex"))
    #expect(PadActionVisuals.adaptedLegend("⌘Z", isWindows: false) == "⌘Z")
    #expect(PadActionVisuals.adaptedLegend("⌘Z", isWindows: true) == "Ctrl+Z")
    #expect(PadActionVisuals.adaptedLegend("⇧⌘Z", isWindows: true) == "Ctrl+Shift+Z")
    #expect(PadActionVisuals.adaptedLegend("⌘Tab", isWindows: true) == "Alt+Tab")
    #expect(PadActionVisuals.adaptedLegend("⌃⌘Q", isWindows: true) == "Win+L")
    #expect(PadActionVisuals.adaptedLegend("⌘Space", isWindows: true) == "Win")
    #expect(PadActionVisuals.adaptedLegend("⌘Q", isWindows: true) == "Alt+F4")
    #expect(PadActionVisuals.adaptedLegend("⌃⇧Tab", isWindows: true) == "Ctrl+Shift+Tab")
    #expect(PadActionVisuals.adaptedLegend("⌘↩", isWindows: true) == "Ctrl+↩")
}

@Test("PadLinkInfo classifies interfaces, labels, and peer-to-peer requirements")
func linkInfoClassificationAndLabels() {
    let awdl = PadLinkInfo.classify(
        interfaceName: "awdl0", isWired: false, isWiFi: true, isLoopback: false,
        remoteAddress: "fe80::1", peerToPeerEnabled: false
    )
    #expect(awdl.medium == .peerToPeer)
    #expect(awdl.medium.requiresPeerToPeer)
    #expect(awdl.peerToPeerActive)
    #expect(awdl.medium.shortLabel == "AWDL")
    #expect(awdl.medium.displayName == "点对点直连 (AWDL)")

    let llw = PadLinkInfo.classify(
        interfaceName: "llw0", isWired: false, isWiFi: false, isLoopback: false,
        remoteAddress: nil, peerToPeerEnabled: false
    )
    #expect(llw.medium == .peerToPeer)

    let wifi = PadLinkInfo.classify(
        interfaceName: "en0", isWired: false, isWiFi: true, isLoopback: false,
        remoteAddress: "192.168.1.10", peerToPeerEnabled: false
    )
    #expect(wifi.medium == .wifiLAN)
    #expect(!wifi.medium.requiresPeerToPeer)
    #expect(!wifi.peerToPeerActive)
    #expect(wifi.medium.shortLabel == "Wi-Fi")

    let usb = PadLinkInfo.classify(
        interfaceName: "en9", isWired: false, isWiFi: false, isLoopback: false,
        remoteAddress: "fe80::2", peerToPeerEnabled: false
    )
    #expect(usb.medium == .usbOrWired)
    #expect(usb.medium.shortLabel == "USB")

    let anpi = PadLinkInfo.classify(
        interfaceName: "anpi0", isWired: false, isWiFi: false, isLoopback: false,
        remoteAddress: nil, peerToPeerEnabled: false
    )
    #expect(anpi.medium == .usbOrWired)

    let wired = PadLinkInfo.classify(
        interfaceName: "en0", isWired: true, isWiFi: false, isLoopback: false,
        remoteAddress: "10.0.0.2", peerToPeerEnabled: false
    )
    #expect(wired.medium == .usbOrWired)

    let loopback = PadLinkInfo.classify(
        interfaceName: "lo0", isWired: false, isWiFi: false, isLoopback: true,
        remoteAddress: "127.0.0.1", peerToPeerEnabled: false
    )
    #expect(loopback.medium == .loopback)
    #expect(loopback.medium.shortLabel == "本机")

    let unknown = PadLinkInfo.classify(
        interfaceName: nil, isWired: false, isWiFi: false, isLoopback: false,
        remoteAddress: nil, peerToPeerEnabled: false
    )
    #expect(unknown.medium == .unknown)
    #expect(unknown.medium.shortLabel == "本地")
}
