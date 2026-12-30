import Foundation

/// Shared discovery and transport constants for YunPad LAN/AWDL connections.
public enum PadServiceConstants {
    public static let bonjourTCPType = "_yunpad._tcp"
    public static let protocolVersion = 2
    public static let maxImageBytes = 700 * 1024
    public static let maxImageSide = 2560
    public static let maxFrameSize = 1_048_576
    public static let maxCapturePreviewBytes = PadScreenCaptureLimits.maxPreviewBytes
    public static let maxCaptureExportBytes = PadScreenCaptureLimits.maxExportBytes
    public static let maxCaptureWindows = PadScreenCaptureLimits.maxWindows
    public static let maxCaptureAnnotations = PadScreenCaptureLimits.maxAnnotations
    public static let maxCapturePointsPerStroke = PadScreenCaptureLimits.maxPointsPerStroke
}

/// ANSI macOS virtual key codes used by YunPad commands.
public enum PadKeyCode: UInt16, Codable, Sendable, CaseIterable {
    case returnKey = 36
    case tab = 48
    case space = 49
    case delete = 51
    case escape = 53
    case command = 55
    case leftShift = 56
    case option = 58
    case control = 59
    case secondaryFn = 63
    case f5 = 96
    case f6 = 97
    case forwardDelete = 117
    case leftArrow = 123
    case rightArrow = 124
    case downArrow = 125
    case upArrow = 126
    case a = 0
    case s = 1
    case d = 2
    case f = 3
    case h = 4
    case g = 5
    case x = 7
    case b = 11
    case q = 12
    case r = 15
    case y = 16
    case t = 17
    case one = 18
    case two = 19
    case three = 20
    case four = 21
    case six = 22
    case five = 23
    case nine = 25
    case seven = 26
    case eight = 28
    case zero = 29
    case rightBracket = 30
    case leftBracket = 33
    case o = 31
    case i = 34
    case p = 35
    case l = 37
    case j = 38
    case k = 40
    case n = 45
    case m = 46
    case z = 6
    case c = 8
    case v = 9
    case w = 13
    case e = 14
    case equal = 24
    case minus = 27
    case u = 32

    public var isModifier: Bool {
        switch self {
        case .command, .leftShift, .option, .control, .secondaryFn:
            return true
        default:
            return false
        }
    }
}

/// Serializable modifier flags matching macOS virtual modifier keys.
public struct PadModifierFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let command = PadModifierFlags(rawValue: 1 << 0)
    public static let shift = PadModifierFlags(rawValue: 1 << 1)
    public static let control = PadModifierFlags(rawValue: 1 << 2)
    public static let option = PadModifierFlags(rawValue: 1 << 3)
    public static let secondaryFn = PadModifierFlags(rawValue: 1 << 4)
}

public enum PadMouseButton: String, Codable, Sendable {
    case left
    case right
    case middle
}

public enum PadScrollPhase: String, Codable, Sendable {
    case began
    case changed
    case ended
}

/// System media control keys forwarded to the macOS host.
public enum PadMediaKey: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case volumeUp
    case volumeDown
    case mute
}

/// Handshake authorization outcome returned by the macOS host after `.hello`.
public enum PadHandshakeStatus: String, Codable, Equatable, Sendable {
    case authorized
    case pendingApproval
    case rejected
    case protocolMismatch
    case challengeRequired
}

/// Deterministic human-verifiable pairing code derived from a device identifier.
public enum PadDeviceIdentity {
    public static func shortCode(for clientID: String) -> String {
        let alphanumerics = clientID
            .uppercased()
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if alphanumerics.count >= 6 {
            return String(alphanumerics.prefix(6))
        }
        if alphanumerics.isEmpty {
            return "000000"
        }
        return alphanumerics + String(repeating: "0", count: 6 - alphanumerics.count)
    }
}

public enum PadDialogAction: String, Codable, Sendable {
    case confirm, cancel
}

/// Display-only metadata. The actual chord is resolved and executed by the host.
public struct PadVoiceInput: Codable, Equatable, Sendable {
    public let name: String
    public let shortcut: String?
    /// A small app icon from the host, independent of the foreground application's icon.
    public let iconPNG: Data?

    public init(name: String, shortcut: String?, iconPNG: Data? = nil) {
        self.name = name
        self.shortcut = shortcut
        self.iconPNG = iconPNG
    }
}

/// Wire command exchanged between the iOS controller and macOS host.
public enum PadCommand: Codable, Equatable, Sendable {
    /// Preserve the original voice button on the wire, including for older mobile clients.
    public static let voiceTrigger = Self.keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)

    case hello(clientID: String, clientName: String, protocolVersion: Int, motionV1: Bool? = nil, identityPublicKey: Data? = nil, ephemeralPublicKey: Data? = nil)
    case authProof(signature: Data)
    case microphoneStart(id: UUID, publicKey: Data)
    case microphoneReady(id: UUID, publicKey: Data)
    case microphoneAudio(id: UUID, packet: Data)
    case microphoneStop(id: UUID, error: String?)
    case motionOffer(port: UInt16, key: Data)
    case motionStart(epoch: UInt64)
    case motionSync(PadMotionSnapshot)
    case helloAck(accepted: Bool, status: PadHandshakeStatus, hostName: String, protocolVersion: Int, reason: String?, ephemeralPublicKey: Data? = nil, challenge: Data? = nil, hostID: UUID? = nil)
    case ping(id: UUID)
    case pong(id: UUID)
    case hostState(hostName: String, appName: String, bundleIdentifier: String?, iconPNG: Data? = nil, extendedKeys: Bool? = nil, mediaKeys: Bool? = nil, imagePaste: Bool? = nil, screenCapture: Bool? = nil, liveView: Bool? = nil, bracketKeys: Bool? = nil, composerFocus: Bool? = nil, voiceInputActive: Bool? = nil, appSwitcher: Bool? = nil, codexThreads: Bool? = nil, phoneMicrophone: Bool? = nil, codexSelection: Bool? = nil, focusNavigation: Bool? = nil, filePaste: Bool? = nil, codexArchive: Bool? = nil, smartAction: Bool? = nil, dialogPrompts: Bool? = nil, bluetoothReminders: Bool? = nil, wakeDisplay: Bool? = nil, sleepControl: Bool? = nil, voiceInput: PadVoiceInput? = nil)
    case reminderPair(request: UUID, publicKey: Data)
    case reminderOffer(request: UUID, service: UUID, publicKey: Data)
    case reminderStop(service: UUID)
    case dialogProbe(request: UUID)
    case dialogState(request: UUID, prompt: PadDialogPrompt?)
    case dialogReply(id: UUID, action: PadDialogAction)
    case smartAction(PadDialogAction, target: String)
    case smartActionFailed(message: String)
    case focusCodexComposer
    case composerFocusFailed
    case focusNavStart
    case focusNavStop
    case focusNavRefresh
    case focusNavMove(direction: PadFocusDirection)
    case focusNavJumpToInput
    case focusNavActivate
    case focusNavState(PadFocusNavState)
    case codexSelectionRequest(request: UUID)
    case codexSelection(request: UUID, thread: PadCodexThread?)
    case codexList(request: UUID, more: Bool, project: UUID? = nil)
    case codexPage(request: UUID, threads: [PadCodexThread], hasMore: Bool, error: String?)
    case codexArchive(request: UUID, thread: UUID)
    case codexArchived(request: UUID, error: String?)
    case codexOpen(request: UUID, thread: UUID)
    case codexOpened(request: UUID, error: String?)
    case runningAppsRequest(requestID: String)
    case runningAppsResponse(requestID: String, apps: [PadRunningApp])
    case activateApp(bundleIdentifier: String)
    case keyTap(keyCode: PadKeyCode, modifiers: PadModifierFlags, emitModifierFlagsChanged: Bool)
    case keyState(keyCode: PadKeyCode, modifiers: PadModifierFlags, isDown: Bool)
    case modifierTap(keyCode: PadKeyCode)
    case sleepDisplay
    case sleepMac
    case wakeDisplay
    case mediaKey(PadMediaKey)
    case pasteFile(requestID: String, chunk: PadFileChunk)
    case pasteImage(requestID: String, data: Data, targetBundleID: String)
    case pasteText(requestID: String, text: String, pressReturnAfter: Bool)
    case pasteResult(requestID: String, ok: Bool, message: String?)
    case pointerDelta(dx: Double, dy: Double)
    case scrollDelta(dx: Double, dy: Double, phase: PadScrollPhase)
    case mouseClick(button: PadMouseButton)
    case mouseButton(button: PadMouseButton, isDown: Bool)
    case approvalRequest(requestID: String, title: String, detail: String, requireBiometric: Bool)
    case approvalResponse(requestID: String, approved: Bool, authenticatedWithBiometrics: Bool, message: String?)
    case approvalCancelled(requestID: String, reason: String?)
    case screenCaptureRequest(requestID: String, displayID: UInt32? = nil, requestPermissionPrompt: Bool = false)
    case screenCaptureFrame(requestID: String, captureID: String, displayID: UInt32, displays: [PadCaptureDisplay], pixelWidth: Int, pixelHeight: Int, windows: [PadCaptureWindow], previewJPEG: Data)
    case screenCaptureError(requestID: String, reason: PadCaptureFailureReason, message: String)
    case screenCaptureCommit(requestID: String, captureID: String, cropRect: PadNormalizedRect, annotations: [PadCaptureAnnotation], action: PadCaptureAction, targetBundleID: String?)
    case screenCaptureCommitResult(requestID: String, ok: Bool, message: String?, extractedText: String? = nil, exportedImage: Data? = nil)
    case screenCaptureCancel(captureID: String)
    case liveViewTargetsRequest(requestID: String)
    case liveViewTargetsResponse(requestID: String, targets: [PadLiveViewTargetItem])
    case liveViewStart(requestID: String, config: PadLiveViewConfig, requestPermissionPrompt: Bool = false)
    case liveViewOffer(requestID: String, streamID: String, port: UInt16, key: Data, metadata: PadLiveViewMetadata)
    case liveViewUpdate(streamID: String, config: PadLiveViewConfig)
    case liveViewState(metadata: PadLiveViewMetadata)
    case liveViewError(requestID: String?, streamID: String?, reason: PadLiveViewFailureReason, message: String)
    case liveViewStop(streamID: String?)
    case liveViewRequestKeyframe(streamID: String)
    case liveViewPointer(streamID: String, point: PadNormalizedPoint, action: PadLiveViewPointerAction)
    case liveViewScroll(streamID: String, point: PadNormalizedPoint, dx: Double, dy: Double, phase: PadScrollPhase)
    case liveViewActivateTarget(streamID: String)

    public var summary: String {
        switch self {
        case .microphoneStart, .microphoneReady, .microphoneStop, .microphoneAudio:
            return "iPhone 麦克风"
        case .motionOffer, .motionStart, .motionSync:
            return "运动通道同步"
        case let .hello(clientID, clientName, version, _, _, _):
            return "hello(\(clientName) [\(PadDeviceIdentity.shortCode(for: clientID))], v\(version))"
        case .authProof:
            return "authProof"
        case .ping: return "ping"
        case .pong: return "pong"
        case let .helloAck(accepted, status, hostName, version, _, _, _, _):
            return "helloAck(\(hostName), \(status.rawValue), accepted=\(accepted), v\(version))"
        case let .hostState(hostName, appName, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            return "hostState(\(hostName): \(appName))"
        case .reminderPair: return "reminderPair"
        case .reminderOffer: return "reminderOffer"
        case .reminderStop: return "reminderStop"
        case .dialogProbe: return "dialogProbe"
        case .dialogState: return "dialogState"
        case .dialogReply: return "dialogReply"
        case .smartAction: return "smartAction"
        case .smartActionFailed: return "smartActionFailed"
        case .focusCodexComposer: return "focusCodexComposer"
        case .composerFocusFailed: return "composerFocusFailed"
        case .focusNavStart: return "focusNavStart"
        case .focusNavStop: return "focusNavStop"
        case .focusNavRefresh: return "focusNavRefresh"
        case let .focusNavMove(direction): return "focusNavMove(\(direction.rawValue))"
        case .focusNavJumpToInput: return "focusNavJumpToInput"
        case .focusNavActivate: return "focusNavActivate"
        case let .focusNavState(state): return "focusNavState(\(state.status.rawValue))"
        case .codexSelectionRequest: return "codexSelectionRequest"
        case .codexSelection: return "codexSelection"
        case .codexList: return "codexList"
        case .codexPage: return "codexPage"
        case .codexArchive: return "codexArchive"
        case .codexArchived: return "codexArchived"
        case .codexOpen: return "codexOpen"
        case .codexOpened: return "codexOpened"
        case .runningAppsRequest:
            return "runningAppsRequest"
        case let .runningAppsResponse(_, apps):
            return "runningAppsResponse(\(apps.count))"
        case let .activateApp(bundleID):
            return "activateApp(\(bundleID))"
        case let .keyTap(keyCode, modifiers, _):
            return "keyTap(\(keyCode), mods=\(modifiers.rawValue))"
        case let .keyState(keyCode, _, isDown):
            return "keyState(\(keyCode), down=\(isDown))"
        case let .modifierTap(keyCode):
            return "modifierTap(\(keyCode))"
        case .sleepDisplay: return "sleepDisplay"
        case .sleepMac: return "sleepMac"
        case .wakeDisplay: return "wakeDisplay"
        case let .mediaKey(key):
            return "mediaKey(\(key.rawValue))"
        case let .pasteFile(_, chunk):
            return "pasteFile(\(chunk.data.count) bytes)"
        case let .pasteImage(_, data, _):
            return "pasteImage(\(data.count) bytes)"
        case let .pasteText(_, text, pressReturnAfter):
            return "pasteText(\(text.count) chars, return=\(pressReturnAfter))"
        case let .pasteResult(_, ok, _):
            return "pasteResult(ok=\(ok))"
        case let .pointerDelta(dx, dy):
            return "pointerDelta(\(Int(dx)), \(Int(dy)))"
        case let .scrollDelta(dx, dy, _):
            return "scrollDelta(\(Int(dx)), \(Int(dy)))"
        case let .mouseClick(button):
            return "mouseClick(\(button.rawValue))"
        case let .mouseButton(button, isDown):
            return "mouseButton(\(button.rawValue), down=\(isDown))"
        case let .approvalRequest(_, title, _, requireBiometric):
            return "approvalRequest(\(title), bio=\(requireBiometric))"
        case let .approvalResponse(_, approved, authenticatedWithBiometrics, _):
            return "approvalResponse(approved=\(approved), bio=\(authenticatedWithBiometrics))"
        case let .approvalCancelled(_, reason):
            return "approvalCancelled(\(reason ?? "cancelled"))"
        case let .screenCaptureRequest(_, displayID, _):
            return "screenCaptureRequest(display=\(displayID.map(String.init) ?? "auto"))"
        case let .screenCaptureFrame(_, _, displayID, _, width, height, windows, preview):
            return "screenCaptureFrame(display=\(displayID), \(width)x\(height), \(windows.count)w, \(preview.count)B)"
        case let .screenCaptureError(_, reason, _):
            return "screenCaptureError(\(reason.rawValue))"
        case let .screenCaptureCommit(_, _, _, annotations, action, _):
            return "screenCaptureCommit(\(action.rawValue), \(annotations.count) strokes)"
        case let .screenCaptureCommitResult(_, ok, _, text, image):
            return "screenCaptureCommitResult(ok=\(ok), ocr=\(text?.count ?? 0), img=\(image?.count ?? 0))"
        case .screenCaptureCancel:
            return "screenCaptureCancel"
        case .liveViewTargetsRequest:
            return "liveViewTargetsRequest"
        case let .liveViewTargetsResponse(_, targets):
            return "liveViewTargetsResponse(\(targets.count))"
        case let .liveViewStart(_, config, _):
            return "liveViewStart(\(config.quality.rawValue), \(config.maxFPS)fps)"
        case let .liveViewOffer(_, _, port, _, metadata):
            return "liveViewOffer(:\(port), \(metadata.resolvedTitle))"
        case let .liveViewUpdate(_, config):
            return "liveViewUpdate(\(config.quality.rawValue), \(config.maxFPS)fps)"
        case let .liveViewState(metadata):
            return "liveViewState(\(metadata.status.rawValue), \(metadata.resolvedTitle))"
        case let .liveViewError(_, _, reason, _):
            return "liveViewError(\(reason.rawValue))"
        case .liveViewStop:
            return "liveViewStop"
        case .liveViewRequestKeyframe:
            return "liveViewRequestKeyframe"
        case let .liveViewPointer(_, _, action):
            return "liveViewPointer(\(action.rawValue))"
        case let .liveViewScroll(_, _, dx, dy, _):
            return "liveViewScroll(\(Int(dx)), \(Int(dy)))"
        case .liveViewActivateTarget:
            return "liveViewActivateTarget"
        }
    }
}

/// Role tint hint for rendering macro buttons on the iOS deck.
public enum PadDeckButtonStyle: String, Codable, Sendable {
    case accent
    case primary
    case destructive
    case standard
}

/// A single programmable shortcut button on the YunPad macro deck.
public struct PadDeckButton: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let command: PadCommand
    public let style: PadDeckButtonStyle
    public let repeatable: Bool

    public init(
        id: String,
        title: String,
        subtitle: String,
        systemImage: String,
        command: PadCommand,
        style: PadDeckButtonStyle = .standard,
        repeatable: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.command = command
        self.style = style
        self.repeatable = repeatable
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        subtitle = try container.decode(String.self, forKey: .subtitle)
        systemImage = try container.decode(String.self, forKey: .systemImage)
        command = try container.decode(PadCommand.self, forKey: .command)
        style = try container.decode(PadDeckButtonStyle.self, forKey: .style)
        repeatable = try container.decodeIfPresent(Bool.self, forKey: .repeatable) ?? false
    }
}

/// Curated macro deck profiles shipped with YunPad.
public enum PadDeckProfile {
    /// The stable voice button ID is also used by saved layouts and gestures.
    public static let vibeCodingDefault: [PadDeckButton] = [
        PadDeckButton(
            id: "voice-f6",
            title: "语音输入",
            subtitle: "F6",
            systemImage: "mic.fill",
            command: .voiceTrigger,
            style: .accent
        ),
        PadDeckButton(
            id: "return",
            title: "回车发送",
            subtitle: "⏎",
            systemImage: "return",
            command: .keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false),
            style: .primary
        ),
        PadDeckButton(
            id: "backspace",
            title: "退格",
            subtitle: "⌫",
            systemImage: "delete.backward",
            command: .keyTap(keyCode: .delete, modifiers: [], emitModifierFlagsChanged: false),
            repeatable: true
        ),
        PadDeckButton(
            id: "tab",
            title: "Tab",
            subtitle: "补全/确认",
            systemImage: "arrow.right.to.line",
            command: .keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false)
        ),
        PadDeckButton(
            id: "shift-tab",
            title: "Shift+Tab",
            subtitle: "切模式",
            systemImage: "arrow.left.to.line",
            command: .keyTap(keyCode: .tab, modifiers: [.shift], emitModifierFlagsChanged: true)
        ),
        PadDeckButton(
            id: "undo-voice",
            title: "撤回语音",
            subtitle: "⌘Z",
            systemImage: "arrow.uturn.backward",
            command: .keyTap(keyCode: .z, modifiers: [.command], emitModifierFlagsChanged: true),
            style: .destructive
        ),
        escape,
        PadDeckButton(
            id: "bare-shift",
            title: "中/英",
            subtitle: "Shift",
            systemImage: "globe",
            command: .modifierTap(keyCode: .leftShift)
        ),
        interrupt,
        PadDeckButton(
            id: "select-all",
            title: "全选",
            subtitle: "⌘A",
            systemImage: "selection.pin.in.out",
            command: .keyTap(keyCode: .a, modifiers: [.command], emitModifierFlagsChanged: true)
        ),
        PadDeckButton(
            id: "zoom-in",
            title: "放大",
            subtitle: "⌘+",
            systemImage: "plus.magnifyingglass",
            command: .keyTap(keyCode: .equal, modifiers: [.command], emitModifierFlagsChanged: true)
        ),
        PadDeckButton(
            id: "zoom-out",
            title: "缩小",
            subtitle: "⌘-",
            systemImage: "minus.magnifyingglass",
            command: .keyTap(keyCode: .minus, modifiers: [.command], emitModifierFlagsChanged: true)
        ),
    ]

    public static let escape = PadDeckButton(
        id: "escape",
        title: "取消",
        subtitle: "Esc",
        systemImage: "xmark.circle",
        command: .keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false)
    )

    public static let interrupt = PadDeckButton(
        id: "interrupt",
        title: "中断",
        subtitle: "⌃C",
        systemImage: "stop.circle",
        command: .keyTap(keyCode: .c, modifiers: [.control], emitModifierFlagsChanged: true),
        style: .destructive
    )

    public static let copy = PadDeckButton(
        id: "copy", title: "复制", subtitle: "⌘C", systemImage: "doc.on.doc",
        command: .keyTap(keyCode: .c, modifiers: [.command], emitModifierFlagsChanged: true)
    )

    public static let paste = PadDeckButton(
        id: "paste", title: "粘贴", subtitle: "⌘V", systemImage: "doc.on.clipboard",
        command: .keyTap(keyCode: .v, modifiers: [.command], emitModifierFlagsChanged: true)
    )

    public static let cut = PadDeckButton(
        id: "cut", title: "剪切", subtitle: "⌘X", systemImage: "scissors",
        command: .keyTap(keyCode: .x, modifiers: [.command], emitModifierFlagsChanged: true),
        style: .destructive
    )

    public static let redo = PadDeckButton(
        id: "redo", title: "重做", subtitle: "⇧⌘Z", systemImage: "arrow.uturn.forward",
        command: .keyTap(keyCode: .z, modifiers: [.command, .shift], emitModifierFlagsChanged: true)
    )

    public static let closeTab = PadDeckButton(
        id: "close-tab", title: "关闭标签", subtitle: "⌘W", systemImage: "xmark.square",
        command: .keyTap(keyCode: .w, modifiers: [.command], emitModifierFlagsChanged: true),
        style: .destructive
    )

    /// Returns true when the given deck button's command is supported by the connected host.
    public static func isSupported(_ button: PadDeckButton, extendedKeys: Bool) -> Bool {
        if case let .keyTap(keyCode, modifiers, _) = button.command, !modifiers.isEmpty {
            return PadShortcut(title: button.title, key: keyCode, modifiers: modifiers)
                .command(extendedKeys: extendedKeys) != nil
        }
        return true
    }

    /// Contextual long-press alternatives for main-deck buttons.
    public static func secondaryActions(for buttonID: String, target: String? = nil) -> [PadDeckButton] {
        if let target, !target.isEmpty, buttonID == "escape" || buttonID == "interrupt" {
            let cancel = PadDeckButton(
                id: "smart-cancel", title: "智能取消", subtitle: "弹窗/问答",
                systemImage: "xmark.circle", command: .smartAction(.cancel, target: target), style: .destructive
            )
            return [cancel, buttonID == "escape" ? interrupt : escape]
        }
        return switch buttonID {
        case "copy": [paste, cut]
        case "undo-voice": [redo]
        case "escape": [interrupt]
        case "interrupt": [escape]
        default: []
        }
    }

    /// Terminal clear-line shortcut replacing GUI Undo when a terminal app is frontmost.
    public static let terminalClearLineButton = PadDeckButton(
        id: "clear-line",
        title: "清空行",
        subtitle: "⌃U",
        systemImage: "delete.left",
        command: .keyTap(keyCode: .u, modifiers: [.control], emitModifierFlagsChanged: true),
        style: .destructive
    )

    private static let terminalNames: Set<String> = [
        "terminal", "iterm", "iterm2", "ghostty", "warp", "tabby", "weterm", "alacritty", "kitty", "终端",
    ]

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.warp-stable",
        "org.tabby",
        "net.kovidgoyal.kitty",
        "org.alacritty",
    ]

    /// Returns true when the active Mac app is a terminal emulator where `Ctrl+U` outperforms `Cmd+Z`.
    public static func isTerminalApp(name: String?, bundleIdentifier: String?) -> Bool {
        if let id = bundleIdentifier?.lowercased(), terminalBundleIDs.contains(id) {
            return true
        }
        if let name = name?.lowercased() {
            return terminalNames.contains { name.contains($0) }
        }
        return false
    }

    /// Macro deck tuned for terminal emulators with `Cmd+Z` swapped to `Ctrl+U` clear-line.
    public static let terminalDeck: [PadDeckButton] = vibeCodingDefault.map { button in
        button.id == "undo-voice" ? terminalClearLineButton : button
    }

    /// Returns a foreground-app-aware deck (`Cmd+Z` undo for GUI apps, `Ctrl+U` clear-line for terminals).
    public static func deck(forFrontmostAppName name: String?, bundleIdentifier: String?) -> [PadDeckButton] {
        PadAppProfile.resolve(frontmostAppName: name, bundleIdentifier: bundleIdentifier).deck
    }
}

/// One acknowledged segment of a single attachment. Offsets are measured in bytes.
public struct PadFileChunk: Codable, Equatable, Sendable {
    public static let maxBytes = 20 * 1024 * 1024
    public static let chunkBytes = 512 * 1024
    public let transferID: UUID
    public let name: String
    public let target: String
    public let total: Int
    public let offset: Int
    public var data: Data

    public init(transferID: UUID, name: String, target: String, total: Int, offset: Int, data: Data) {
        self.transferID = transferID
        self.name = name
        self.target = target
        self.total = total
        self.offset = offset
        self.data = data
    }

    public static func validName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255 &&
            name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:\\"))) == nil
    }
}
