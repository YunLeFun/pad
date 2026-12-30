import Foundation
import PadProtocol

/// Outcome of executing a single command on the host machine.
public struct PadCommandExecutionResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String?
    public let restoredClipboard: Bool

    public init(ok: Bool, message: String? = nil, restoredClipboard: Bool = true) {
        self.ok = ok
        self.message = message
        self.restoredClipboard = restoredClipboard
    }
}

/// Executes incoming wire commands on the host machine.
public protocol PadCommandExecutor: Sendable {
    @discardableResult
    func execute(_ command: PadCommand) -> PadCommandExecutionResult
    #if os(macOS)
    func executeVoiceShortcut(_ shortcut: MacVoiceShortcut) -> PadCommandExecutionResult
    #endif
    func releaseTransientInputState()
    func copyPNGToClipboard(_ pngData: Data) -> PadCommandExecutionResult
    func copyTextToClipboard(_ text: String) -> PadCommandExecutionResult
    func pasteCapturedPNG(_ pngData: Data, targetBundleID: String?) -> PadCommandExecutionResult
    func pasteCapturedText(_ text: String) -> PadCommandExecutionResult
    @discardableResult
    func liveViewPointer(at globalPoint: CGPoint, action: PadLiveViewPointerAction, targetBundleID: String?, targetWindowID: UInt32?) -> Bool
    @discardableResult
    func liveViewScroll(at globalPoint: CGPoint, dx: Double, dy: Double, phase: PadScrollPhase, targetBundleID: String?, targetWindowID: UInt32?) -> Bool
    @discardableResult
    func activateApplication(bundleID: String) -> Bool
}

public extension PadCommandExecutor {
    #if os(macOS)
    func executeVoiceShortcut(_ shortcut: MacVoiceShortcut) -> PadCommandExecutionResult {
        guard shortcut == .f6 else { return .init(ok: false, message: "当前执行器不支持该语音快捷键。") }
        return execute(.voiceTrigger)
    }
    #endif
    func releaseTransientInputState() {}
    func copyPNGToClipboard(_ pngData: Data) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: false, message: "当前平台不支持写入图片到剪贴板")
    }
    func copyTextToClipboard(_ text: String) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: false, message: "当前平台不支持写入文字到剪贴板")
    }
    func pasteCapturedPNG(_ pngData: Data, targetBundleID: String?) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: false, message: "当前平台不支持粘贴截图")
    }
    func pasteCapturedText(_ text: String) -> PadCommandExecutionResult {
        PadCommandExecutionResult(ok: false, message: "当前平台不支持粘贴识别文字")
    }
    @discardableResult
    func liveViewPointer(at globalPoint: CGPoint, action: PadLiveViewPointerAction, targetBundleID: String?, targetWindowID: UInt32?) -> Bool {
        false
    }
    @discardableResult
    func liveViewScroll(at globalPoint: CGPoint, dx: Double, dy: Double, phase: PadScrollPhase, targetBundleID: String?, targetWindowID: UInt32?) -> Bool {
        false
    }
    @discardableResult
    func activateApplication(bundleID: String) -> Bool {
        false
    }
}

#if os(macOS)
import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Snapshot of a single pasteboard representation (`type` UTI + raw bytes).
public struct PadPasteboardEntry: Equatable, Sendable {
    public let type: String
    public let data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }
}

/// Snapshot of a single pasteboard item containing all of its readable representations.
public struct PadPasteboardItemSnapshot: Equatable, Sendable {
    public let entries: [PadPasteboardEntry]

    public init(entries: [PadPasteboardEntry]) {
        self.entries = entries
    }
}

public enum PadPasteboardRestoreOutcome: Equatable, Sendable {
    case restored
    case skippedOwnershipChanged
    case failedPreparation
    case failedWrite
}

/// Abstraction over `NSPasteboard` so clipboard ownership and failure paths are unit-testable.
@MainActor
public protocol PadPasteboardAccess: AnyObject {
    var changeCount: Int { get }
    func captureSnapshot() -> [PadPasteboardItemSnapshot]?
    func clearContents() -> Int
    func setString(_ string: String) -> Bool
    func setPNG(_ data: Data) -> Bool
    func setFileURL(_ url: URL) -> Bool
    func restoreSnapshot(
        _ snapshot: [PadPasteboardItemSnapshot],
        expectedChangeCount: Int
    ) -> PadPasteboardRestoreOutcome
}

@MainActor
protocol PadPasteboardRestoreOperations: AnyObject {
    var changeCount: Int { get }
    func prepareItems(from snapshot: [PadPasteboardItemSnapshot]) -> [NSPasteboardItem]?
    func clearContents() -> Int
    func writeItems(_ items: [NSPasteboardItem]) -> Bool
}

@MainActor
private final class NSPasteboardRestoreOperations: PadPasteboardRestoreOperations {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    func prepareItems(from snapshot: [PadPasteboardItemSnapshot]) -> [NSPasteboardItem]? {
        var items: [NSPasteboardItem] = []
        items.reserveCapacity(snapshot.count)
        for itemSnapshot in snapshot {
            let item = NSPasteboardItem()
            for entry in itemSnapshot.entries {
                guard item.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.type)) else {
                    return nil
                }
            }
            items.append(item)
        }
        return items
    }

    func clearContents() -> Int {
        pasteboard.clearContents()
    }

    func writeItems(_ items: [NSPasteboardItem]) -> Bool {
        pasteboard.writeObjects(items)
    }
}

@MainActor
public final class SystemPadPasteboardAccess: PadPasteboardAccess {
    public static let maxSnapshotTotalBytes = 16 * 1024 * 1024

    private let pasteboard: NSPasteboard
    private let restoreOps: any PadPasteboardRestoreOperations
    private let maxSnapshotTotalBytes: Int

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.restoreOps = NSPasteboardRestoreOperations(pasteboard: pasteboard)
        self.maxSnapshotTotalBytes = Self.maxSnapshotTotalBytes
    }

    init(
        pasteboard: NSPasteboard,
        restoreOps: any PadPasteboardRestoreOperations,
        maxSnapshotTotalBytes: Int = SystemPadPasteboardAccess.maxSnapshotTotalBytes
    ) {
        self.pasteboard = pasteboard
        self.restoreOps = restoreOps
        self.maxSnapshotTotalBytes = maxSnapshotTotalBytes
    }

    public var changeCount: Int {
        restoreOps.changeCount
    }

    static func isSkippableEmptyMetadataType(_ rawType: String) -> Bool {
        switch rawType {
        case "org.nspasteboard.TransientType",
             "org.nspasteboard.AutoGeneratedType",
             "com.apple.pasteboard.promised-file-content-type",
             "com.apple.NSFilePromiseItemMetaData",
             "com.apple.pasteboard.promised-file-url":
            return true
        default:
            return rawType.hasPrefix("CorePasteboardFlavorType ")
        }
    }

    public func captureSnapshot() -> [PadPasteboardItemSnapshot]? {
        guard let items = pasteboard.pasteboardItems else {
            return (pasteboard.types?.isEmpty ?? true) ? [] : nil
        }
        if items.isEmpty {
            return (pasteboard.types?.isEmpty ?? true) ? [] : nil
        }
        var totalBytes = 0
        var snapshot: [PadPasteboardItemSnapshot] = []
        snapshot.reserveCapacity(items.count)
        for item in items {
            var entries: [PadPasteboardEntry] = []
            entries.reserveCapacity(item.types.count)
            for type in item.types {
                guard let data = item.data(forType: type) else {
                    if Self.isSkippableEmptyMetadataType(type.rawValue) {
                        continue
                    }
                    // Abort rather than silently dropping unreadable/promised content representations.
                    return nil
                }
                totalBytes += data.count
                guard totalBytes <= maxSnapshotTotalBytes else {
                    return nil
                }
                entries.append(PadPasteboardEntry(type: type.rawValue, data: data))
            }
            guard !entries.isEmpty else {
                return nil
            }
            snapshot.append(PadPasteboardItemSnapshot(entries: entries))
        }
        return snapshot
    }

    public func clearContents() -> Int {
        restoreOps.clearContents()
    }

    public func setFileURL(_ url: URL) -> Bool {
        pasteboard.setString(url.absoluteString, forType: .fileURL)
    }

    public func setPNG(_ data: Data) -> Bool {
        pasteboard.setData(data, forType: .png)
    }

    public func setString(_ string: String) -> Bool {
        pasteboard.setString(string, forType: .string)
    }

    public func restoreSnapshot(
        _ snapshot: [PadPasteboardItemSnapshot],
        expectedChangeCount: Int
    ) -> PadPasteboardRestoreOutcome {
        // Construct and validate every item BEFORE clearing so a failed preparation never wipes the clipboard.
        guard let items = restoreOps.prepareItems(from: snapshot) else {
            return .failedPreparation
        }

        guard restoreOps.changeCount == expectedChangeCount else {
            return .skippedOwnershipChanged
        }

        let clearedCount = restoreOps.clearContents()
        guard !items.isEmpty else {
            return .restored
        }

        guard restoreOps.changeCount == clearedCount else {
            return .skippedOwnershipChanged
        }

        return restoreOps.writeItems(items) ? .restored : .failedWrite
    }
}

enum PadKeyboardEventSpec: Equatable, Sendable {
    case flagsChanged(keyCode: UInt16, flagsRawValue: UInt64, delayAfterUs: useconds_t)
    case keyDown(keyCode: UInt16, flagsRawValue: UInt64, delayAfterUs: useconds_t)
    case keyUp(keyCode: UInt16, flagsRawValue: UInt64, delayAfterUs: useconds_t)
    case systemDefinedKey(keyType: Int32, isDown: Bool, delayAfterUs: useconds_t)
}

/// Injects native macOS keyboard, modifier (`flagsChanged`), pointer, and clipboard-paste events.
/// Call `execute(_:)` from a background serial queue to preserve strict ordering without blocking the main actor.
public final class MacCGEventInjector: PadCommandExecutor, @unchecked Sendable {
    typealias KeyboardEventBuilder = @Sendable (PadKeyboardEventSpec) -> CGEvent?
    typealias KeyboardEventPoster = @Sendable (CGEvent) -> Void

    private let pasteboardFactory: @MainActor @Sendable () -> any PadPasteboardAccess
    private let frontmostID: @MainActor @Sendable () -> String?
    private let accessibilityProvider: @Sendable () -> Bool
    private let pasteAction: (@Sendable (_ pressReturnAfter: Bool) -> PadCommandExecutionResult)?
    private let eventBuilder: KeyboardEventBuilder
    private let eventPoster: KeyboardEventPoster
    private let activeCodexPoster: @Sendable () -> KeyboardEventPoster?
    private let heldButtonsLock = NSLock()
    private var heldButtons: Set<PadMouseButton> = []

    public init(
        frontmostID: @escaping @MainActor @Sendable () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        pasteboardFactory: @escaping @MainActor @Sendable () -> any PadPasteboardAccess = { SystemPadPasteboardAccess() },
        accessibilityProvider: @escaping @Sendable () -> Bool = { MacCGEventInjector.hasAccessibilityPermission },
        pasteAction: (@Sendable (_ pressReturnAfter: Bool) -> PadCommandExecutionResult)? = nil
    ) {
        self.frontmostID = frontmostID
        self.pasteboardFactory = pasteboardFactory
        self.accessibilityProvider = accessibilityProvider
        self.pasteAction = pasteAction
        self.eventBuilder = Self.defaultBuildEvent
        self.eventPoster = { $0.post(tap: .cghidEventTap) }
        self.activeCodexPoster = {
            guard let app = NSRunningApplication.runningApplications(
                withBundleIdentifier: PadAppProfile.codexBundleID
            ).first(where: \.isActive) else { return nil }
            let pid = app.processIdentifier
            return { $0.postToPid(pid) }
        }
    }

    init(
        frontmostID: @escaping @MainActor @Sendable () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        pasteboardFactory: @escaping @MainActor @Sendable () -> any PadPasteboardAccess = { SystemPadPasteboardAccess() },
        accessibilityProvider: @escaping @Sendable () -> Bool = { MacCGEventInjector.hasAccessibilityPermission },
        pasteAction: (@Sendable (_ pressReturnAfter: Bool) -> PadCommandExecutionResult)? = nil,
        eventBuilder: @escaping KeyboardEventBuilder,
        eventPoster: @escaping KeyboardEventPoster,
        activeCodexPoster: @escaping @Sendable () -> KeyboardEventPoster? = { nil }
    ) {
        self.frontmostID = frontmostID
        self.pasteboardFactory = pasteboardFactory
        self.accessibilityProvider = accessibilityProvider
        self.pasteAction = pasteAction
        self.eventBuilder = eventBuilder
        self.eventPoster = eventPoster
        self.activeCodexPoster = activeCodexPoster
    }

    public static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    public static func requestAccessibilityPermission() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }

    public static let tempFileRelayDirectoryName = "yunpad-paste-files"

    static func tempFileRelayRoot(base: URL = FileManager.default.temporaryDirectory) -> URL {
        base.appendingPathComponent(tempFileRelayDirectoryName, isDirectory: true)
    }

    /// Removes stale temporary directories left behind by previous file-paste relays.
    public static func cleanupStaleTemporaryFiles(
        in root: URL? = nil,
        olderThan maxAge: TimeInterval = 3600,
        now: Date = Date()
    ) {
        let targetRoot = root ?? tempFileRelayRoot()
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: targetRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: []
        ) else {
            return
        }
        let cutoff = now.addingTimeInterval(-maxAge)
        for entry in children {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let timestamp = values?.contentModificationDate ?? values?.creationDate
            guard timestamp == nil || timestamp! < cutoff else { continue }
            try? fm.removeItem(at: entry)
        }
    }

    @discardableResult
    public func execute(_ command: PadCommand) -> PadCommandExecutionResult {
        switch command {
        case .wakeDisplay, .reminderPair, .reminderOffer, .reminderStop, .dialogProbe, .dialogState, .dialogReply,
             .ping, .pong, .microphoneStart, .microphoneReady, .microphoneAudio, .microphoneStop, .motionOffer, .motionStart, .motionSync, .hello, .authProof, .helloAck, .hostState, .pasteResult, .composerFocusFailed, .smartActionFailed,
             .focusNavStart, .focusNavStop, .focusNavRefresh, .focusNavMove, .focusNavJumpToInput, .focusNavActivate, .focusNavState,
             .codexSelectionRequest, .codexSelection, .codexList, .codexPage, .codexOpen, .codexOpened, .codexArchive, .codexArchived,
             .runningAppsRequest, .runningAppsResponse, .activateApp,
             .approvalRequest, .approvalResponse, .approvalCancelled,
             .screenCaptureRequest, .screenCaptureFrame, .screenCaptureError,
             .screenCaptureCommit, .screenCaptureCommitResult, .screenCaptureCancel,
             .liveViewTargetsRequest, .liveViewTargetsResponse, .liveViewStart, .liveViewOffer,
             .liveViewUpdate, .liveViewState, .liveViewError, .liveViewStop,
             .liveViewRequestKeyframe, .liveViewPointer, .liveViewScroll, .liveViewActivateTarget:
            return PadCommandExecutionResult(ok: true)
        case let .smartAction(action, target):
            return MacFocusNavigationService.performSmartAction(action, target: target)
        case .focusCodexComposer:
            return PadCommandExecutionResult(ok: CodexComposer.focus())
        case let .keyTap(keyCode, modifiers, emitModifierFlagsChanged):
            let ok = keyTap(
                keyCode: keyCode,
                modifiers: modifiers,
                emitModifierFlagsChanged: emitModifierFlagsChanged
            )
            return PadCommandExecutionResult(ok: ok, message: ok ? nil : "Mac 键盘事件创建失败")
        case let .keyState(keyCode, modifiers, isDown):
            let ok = keyState(keyCode: keyCode, modifiers: modifiers, isDown: isDown)
            return PadCommandExecutionResult(ok: ok, message: ok ? nil : "Mac 键盘事件创建失败")
        case let .modifierTap(keyCode):
            let ok = modifierTap(keyCode: keyCode)
            return PadCommandExecutionResult(ok: ok, message: ok ? nil : "Mac 修饰键事件创建失败")
        case .sleepDisplay, .sleepMac:
            // Run on the serial command queue. Only fixed, one-shot actions are allowed.
            let displayOnly = command == .sleepDisplay
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = [displayOnly ? "displaysleepnow" : "sleepnow"]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 { return .init(ok: true) }
            } catch {
                return .init(ok: false, message: "无法启动 Mac 电源管理工具。")
            }
            return .init(ok: false, message: displayOnly ? "Mac 无法熄屏。" : "Mac 无法进入睡眠。")
        case let .mediaKey(key):
            let ok = mediaKeyTap(key)
            return PadCommandExecutionResult(ok: ok, message: ok ? nil : "Mac 媒体键事件创建失败")
        case let .pasteText(_, text, pressReturnAfter):
            guard !text.isEmpty else { return .init(ok: false, message: "文本为空") }
            return pasteSerialized(.text(text), pressReturnAfter: pressReturnAfter)
        case let .pasteFile(_, file):
            guard file.offset == 0, file.data.count == file.total, !file.target.isEmpty,
                  (1...PadFileChunk.maxBytes).contains(file.total), PadFileChunk.validName(file.name) else {
                return .init(ok: false, message: "文件无效或过大")
            }
            let root = Self.tempFileRelayRoot()
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let url = directory.appendingPathComponent(file.name)
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
            } catch { return .init(ok: false, message: "Mac 无法创建临时目录") }
            do {
                try file.data.write(to: url, options: .withoutOverwriting)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                return .init(ok: false, message: "Mac 无法写入临时文件")
            }
            let result = pasteSerialized(.file(url, file.target), pressReturnAfter: false)
            // Some apps defer opening the URL until the user sends their message.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + (result.ok ? 3600 : 0)) {
                try? FileManager.default.removeItem(at: directory)
            }
            return result
        case let .pasteImage(_, data, target):
            guard !target.isEmpty, let png = Self.normalizedPNG(data) else {
                return .init(ok: false, message: "图片无效或尺寸过大")
            }
            return pasteSerialized(.image(png, target), pressReturnAfter: false)
        case let .pointerDelta(dx, dy):
            pointerDelta(dx: dx, dy: dy)
            return PadCommandExecutionResult(ok: true)
        case let .scrollDelta(dx, dy, phase):
            scrollDelta(dx: dx, dy: dy, phase: phase)
            return PadCommandExecutionResult(ok: true)
        case let .mouseClick(button):
            mouseClick(button: button)
            return PadCommandExecutionResult(ok: true)
        case let .mouseButton(button, isDown):
            mouseButton(button: button, isDown: isDown)
            return PadCommandExecutionResult(ok: true)
        }
    }

    public func executeVoiceShortcut(_ shortcut: MacVoiceShortcut) -> PadCommandExecutionResult {
        guard accessibilityProvider() else {
            return .init(ok: false, message: "请在 Mac「系统设置 → 隐私与安全性 → 辅助功能」中允许云板控制键盘。")
        }
        let ok = buildAndPost(shortcut.eventSpecs)
        return .init(ok: ok, message: ok ? nil : "Mac 语音快捷键事件创建失败")
    }

    /// Posts a pre-validated standalone `flagsChanged` press/release pair so IMEs like WeType
    /// detect bare Shift toggles without leaving unmatched modifier state on failure.
    @discardableResult
    public func modifierTap(keyCode: PadKeyCode) -> Bool {
        guard let flag = cgModifierFlag(for: keyCode) else { return false }
        let specs: [PadKeyboardEventSpec] = [
            .flagsChanged(keyCode: keyCode.rawValue, flagsRawValue: flag.rawValue, delayAfterUs: 40_000),
            .flagsChanged(keyCode: keyCode.rawValue, flagsRawValue: 0, delayAfterUs: 0),
        ]
        return buildAndPost(specs)
    }

    /// Posts a pre-validated system-defined media key press/release pair (volume up/down/mute).
    @discardableResult
    public func mediaKeyTap(_ key: PadMediaKey) -> Bool {
        buildAndPost(mediaKeySpecs(for: key))
    }

    func mediaKeySpecs(for key: PadMediaKey) -> [PadKeyboardEventSpec] {
        let keyType: Int32 = switch key {
        case .volumeUp: 0 // NX_KEYTYPE_SOUND_UP
        case .volumeDown: 1 // NX_KEYTYPE_SOUND_DOWN
        case .mute: 7 // NX_KEYTYPE_MUTE
        }
        return [
            .systemDefinedKey(keyType: keyType, isDown: true, delayAfterUs: 25_000),
            .systemDefinedKey(keyType: keyType, isDown: false, delayAfterUs: 0),
        ]
    }

    /// Pre-builds the entire key + modifier event sequence before posting a single event,
    /// guaranteeing paired modifier transitions with zero unmatched presses on creation failure.
    @discardableResult
    public func keyTap(keyCode: PadKeyCode, modifiers: PadModifierFlags, emitModifierFlagsChanged: Bool) -> Bool {
        let specs = keyTapSpecs(
            keyCode: keyCode,
            modifiers: modifiers,
            emitModifierFlagsChanged: emitModifierFlagsChanged
        )
        // Pin the full archive chord to the active Codex process so global
        // screenshot hotkeys cannot consume it. Never retry it globally.
        if keyCode == .a, modifiers == [.command, .shift], let poster = activeCodexPoster() {
            guard let prepared = buildPreparedEvents(from: specs) else { return false }
            postPreparedEvents(prepared, using: poster)
            return true
        }
        return buildAndPost(specs)
    }

    @discardableResult
    public func keyState(keyCode: PadKeyCode, modifiers: PadModifierFlags, isDown: Bool) -> Bool {
        let spec: PadKeyboardEventSpec
        if keyCode.isModifier {
            let flags = isDown ? (cgModifierFlag(for: keyCode) ?? []) : []
            spec = .flagsChanged(keyCode: keyCode.rawValue, flagsRawValue: flags.rawValue, delayAfterUs: 0)
        } else {
            let cgFlags = eventFlags(for: keyCode, modifiers: modifiers)
            spec = isDown
                ? .keyDown(keyCode: keyCode.rawValue, flagsRawValue: cgFlags.rawValue, delayAfterUs: 0)
                : .keyUp(keyCode: keyCode.rawValue, flagsRawValue: cgFlags.rawValue, delayAfterUs: 0)
        }
        return buildAndPost([spec])
    }

    func keyTapSpecs(
        keyCode: PadKeyCode,
        modifiers: PadModifierFlags,
        emitModifierFlagsChanged: Bool
    ) -> [PadKeyboardEventSpec] {
        var specs: [PadKeyboardEventSpec] = []
        let cgFlags = eventFlags(for: keyCode, modifiers: modifiers)

        if emitModifierFlagsChanged && !modifiers.isEmpty {
            let downSpecs = modifierTransitionSpecs(modifiers: modifiers, isDown: true)
            specs.append(contentsOf: downSpecs)
            if !downSpecs.isEmpty {
                let last = specs.removeLast()
                specs.append(last.withDelay(12_000))
            }
        }

        specs.append(.keyDown(keyCode: keyCode.rawValue, flagsRawValue: cgFlags.rawValue, delayAfterUs: 25_000))
        specs.append(
            .keyUp(
                keyCode: keyCode.rawValue,
                flagsRawValue: cgFlags.rawValue,
                delayAfterUs: (emitModifierFlagsChanged && !modifiers.isEmpty) ? 12_000 : 0
            )
        )

        if emitModifierFlagsChanged && !modifiers.isEmpty {
            specs.append(contentsOf: modifierTransitionSpecs(modifiers: modifiers, isDown: false))
        }
        return specs
    }

    private func buildPreparedEvents(from specs: [PadKeyboardEventSpec]) -> [(CGEvent, useconds_t)]? {
        var prepared: [(CGEvent, useconds_t)] = []
        prepared.reserveCapacity(specs.count)
        for spec in specs {
            guard let event = eventBuilder(spec) else {
                return nil
            }
            prepared.append((event, spec.delayAfterUs))
        }
        return prepared
    }

    private func postPreparedEvents(_ events: [(CGEvent, useconds_t)], using poster: KeyboardEventPoster? = nil) {
        for (event, delayUs) in events {
            (poster ?? eventPoster)(event)
            if delayUs > 0 {
                usleep(delayUs)
            }
        }
    }

    private func buildAndPost(_ specs: [PadKeyboardEventSpec]) -> Bool {
        guard let prepared = buildPreparedEvents(from: specs) else {
            return false
        }
        postPreparedEvents(prepared)
        return true
    }

    private enum PastePreparation: Sendable {
        case ready(snapshot: [PadPasteboardItemSnapshot], injectedChangeCount: Int)
        case failed(PadCommandExecutionResult)
    }

    public func copyPNGToClipboard(_ pngData: Data) -> PadCommandExecutionResult {
        guard !pngData.isEmpty else {
            return PadCommandExecutionResult(ok: false, message: "截图数据为空")
        }
        return writeToClipboard { pasteboard in
            pasteboard.setPNG(pngData)
        }
    }

    public func copyTextToClipboard(_ text: String) -> PadCommandExecutionResult {
        guard !text.isEmpty else {
            return PadCommandExecutionResult(ok: false, message: "文本为空")
        }
        return writeToClipboard { pasteboard in
            pasteboard.setString(text)
        }
    }

    public func pasteCapturedPNG(_ pngData: Data, targetBundleID: String?) -> PadCommandExecutionResult {
        guard !pngData.isEmpty else {
            return PadCommandExecutionResult(ok: false, message: "截图数据为空")
        }
        let target = targetBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return pasteSerialized(.image(pngData, (target?.isEmpty == false) ? target : nil), pressReturnAfter: false)
    }

    public func pasteCapturedText(_ text: String) -> PadCommandExecutionResult {
        guard !text.isEmpty else {
            return PadCommandExecutionResult(ok: false, message: "文本为空")
        }
        return pasteSerialized(.text(text), pressReturnAfter: false)
    }

    private func writeToClipboard(_ writer: @MainActor (any PadPasteboardAccess) -> Bool) -> PadCommandExecutionResult {
        let factory = pasteboardFactory
        return runOnMainSync {
            let pasteboard = factory()
            let beforeCount = pasteboard.changeCount
            let afterClearCount = pasteboard.clearContents()
            guard pasteboard.changeCount == afterClearCount, afterClearCount != beforeCount else {
                return PadCommandExecutionResult(
                    ok: false,
                    message: "Mac 剪贴板已被其他应用更新，写入失败",
                    restoredClipboard: false
                )
            }
            guard writer(pasteboard) else {
                return PadCommandExecutionResult(
                    ok: false,
                    message: "写入 Mac 剪贴板失败",
                    restoredClipboard: false
                )
            }
            guard pasteboard.changeCount == afterClearCount else {
                return PadCommandExecutionResult(
                    ok: false,
                    message: "写入 Mac 剪贴板期间被其他应用更新",
                    restoredClipboard: false
                )
            }
            return PadCommandExecutionResult(ok: true)
        }
    }

    /// Runs the full paste sequence synchronously on the caller's serial executor queue so subsequent
    /// commands (such as Return) and rapid successive pastes cannot interleave or clobber the clipboard.
    private enum Content: Sendable {
        case text(String)
        case image(Data, String?)
        case file(URL, String)

        var isText: Bool { if case .text = self { true } else { false } }

        var target: String? {
            switch self {
            case .text: nil
            case .image(_, let target): target
            case .file(_, let target): target
            }
        }
    }

    // Bound decoded dimensions before allocating pixels. Publish only a fresh PNG.
    private static func normalizedPNG(_ data: Data) -> Data? {
        guard data.count <= PadServiceConstants.maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type),
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...PadServiceConstants.maxImageSide).contains(max(w, h)), min(w, h) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func pasteSerialized(_ content: Content, pressReturnAfter: Bool) -> PadCommandExecutionResult {
        guard accessibilityProvider() else {
            return PadCommandExecutionResult(ok: false, message: "Mac 未授予辅助功能权限，请先在系统设置中开启")
        }

        // Pre-allocate the entire keyboard sequence (Cmd+V and optional Return) BEFORE touching the clipboard.
        // If any CGEvent creation fails, we abort cleanly with zero partial events or clipboard churn.
        var preparedCmdV: [(CGEvent, useconds_t)] = []
        var preparedReturn: [(CGEvent, useconds_t)] = []
        if pasteAction == nil {
            let cmdVSpecs = keyTapSpecs(keyCode: .v, modifiers: [.command], emitModifierFlagsChanged: true)
            guard let cmdV = buildPreparedEvents(from: cmdVSpecs) else {
                return PadCommandExecutionResult(ok: false, message: "Mac 键盘事件创建失败，已取消粘贴")
            }
            preparedCmdV = cmdV

            if pressReturnAfter {
                let returnSpecs = keyTapSpecs(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false)
                guard let returnEvents = buildPreparedEvents(from: returnSpecs) else {
                    return PadCommandExecutionResult(ok: false, message: "Mac 自动回车事件创建失败，已取消粘贴")
                }
                preparedReturn = returnEvents
            }
        }

        let factory = pasteboardFactory
        let preparation: PastePreparation = runOnMainSync {
            let pasteboard = factory()
            let beforeCount = pasteboard.changeCount
            guard let captured = pasteboard.captureSnapshot(),
                  pasteboard.changeCount == beforeCount else {
                return .failed(
                    PadCommandExecutionResult(
                        ok: false,
                        message: "Mac 剪贴板包含暂不可备份内容，已取消粘贴以防覆盖"
                    )
                )
            }

            if let target = content.target, self.frontmostID() != target {
                return .failed(.init(ok: false, message: "Mac 前台应用已切换，已取消粘贴"))
            }
            let afterClearCount = pasteboard.clearContents()
            guard pasteboard.changeCount == afterClearCount else {
                return .failed(
                    PadCommandExecutionResult(
                        ok: false,
                        message: "Mac 剪贴板已被其他应用更新，已取消粘贴",
                        restoredClipboard: false
                    )
                )
            }

            let written = switch content {
            case .text(let text): pasteboard.setString(text)
            case .image(let png, _): pasteboard.setPNG(png)
            case .file(let url, _): pasteboard.setFileURL(url)
            }
            guard written else {
                let restore = pasteboard.restoreSnapshot(captured, expectedChangeCount: afterClearCount)
                let (message, restored) = Self.describePrePasteRestoreFailure(restore)
                return .failed(
                    PadCommandExecutionResult(
                        ok: false,
                        message: message,
                        restoredClipboard: restored
                    )
                )
            }

            // On macOS, a write goes into the cleared pasteboard without changing `afterClearCount`.
            // Any deviation means another process modified the clipboard mid-write; abort before pasting.
            guard pasteboard.changeCount == afterClearCount else {
                return .failed(
                    PadCommandExecutionResult(
                        ok: false,
                        message: "写入 Mac 剪贴板期间被其他应用更新，已取消粘贴以防误贴",
                        restoredClipboard: false
                    )
                )
            }

            return .ready(snapshot: captured, injectedChangeCount: afterClearCount)
        }

        guard case let .ready(snapshot, injectedCount) = preparation else {
            if case let .failed(result) = preparation {
                return result
            }
            return PadCommandExecutionResult(ok: false, message: "Mac 剪贴板准备失败")
        }

        let injectionResult: PadCommandExecutionResult
        if !content.isText,
           !runOnMainSync({ (content.target == nil || self.frontmostID() == content.target) && factory().changeCount == injectedCount }) {
            injectionResult = .init(ok: false, message: "应用或剪贴板已改变，已取消粘贴")
        } else if let pasteAction {
            injectionResult = pasteAction(pressReturnAfter)
        } else {
            postPreparedEvents(preparedCmdV)
            // Give the target app time to consume Cmd+V before sending Return or restoring the clipboard.
            usleep(80_000)

            if pressReturnAfter {
                postPreparedEvents(preparedReturn)
            }

            usleep(170_000)
            injectionResult = PadCommandExecutionResult(ok: true)
        }

        return runOnMainSync {
            let pasteboard = factory()
            let restoreOutcome = pasteboard.restoreSnapshot(snapshot, expectedChangeCount: injectedCount)
            var messages: [String] = []
            if let existing = injectionResult.message, !existing.isEmpty {
                messages.append(existing)
            }
            let restoredClipboard: Bool
            switch restoreOutcome {
            case .restored:
                restoredClipboard = true
            case .skippedOwnershipChanged:
                restoredClipboard = false
                messages.append(
                    injectionResult.ok
                        ? "剪贴板已被其他应用更新，已跳过回滚"
                        : "剪贴板已被其他应用更新，已跳过回滚"
                )
            case .failedPreparation, .failedWrite:
                restoredClipboard = false
                messages.append("恢复原剪贴板失败")
            }

            let combinedMessage = messages.isEmpty ? nil : messages.joined(separator: "；")
            return PadCommandExecutionResult(
                ok: injectionResult.ok,
                message: combinedMessage,
                restoredClipboard: restoredClipboard
            )
        }
    }

    private static func describePrePasteRestoreFailure(_ outcome: PadPasteboardRestoreOutcome) -> (String, Bool) {
        switch outcome {
        case .restored:
            return ("写入 Mac 剪贴板失败，已恢复原剪贴板", true)
        case .skippedOwnershipChanged:
            return ("写入 Mac 剪贴板失败，且剪贴板已被其他应用更新，已跳过回滚", false)
        case .failedPreparation, .failedWrite:
            return ("写入 Mac 剪贴板失败，且恢复原剪贴板失败", false)
        }
    }

    private func runOnMainSync<T: Sendable>(_ work: @MainActor () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }

    public func releaseTransientInputState() {
        let buttons = heldButtonsLock.withLock { Array(heldButtons) }
        guard !buttons.isEmpty else { return }
        let at = CGEvent(source: nil)?.location ?? .zero
        let source = CGEventSource(stateID: .hidSystemState)
        var released: [PadMouseButton] = []
        for button in buttons {
            let (_, upType, cgButton) = cgMouseSpec(for: button)
            var posted = false
            for _ in 0..<3 {
                if let event = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: at, mouseButton: cgButton) {
                    event.post(tap: .cghidEventTap)
                    posted = true
                    break
                }
                usleep(5_000)
            }
            if posted {
                released.append(button)
            }
        }
        if !released.isEmpty {
            heldButtonsLock.withLock {
                for button in released {
                    heldButtons.remove(button)
                }
            }
        }
    }

    public func pointerDelta(dx: Double, dy: Double) {
        let current = CGEvent(source: nil)?.location ?? .zero
        let next = clampToActiveDisplays(CGPoint(x: current.x + dx, y: current.y + dy))
        let realDX = next.x - current.x
        let realDY = next.y - current.y
        let draggedButton: PadMouseButton? = heldButtonsLock.withLock {
            if heldButtons.contains(.left) { return .left }
            if heldButtons.contains(.right) { return .right }
            return nil
        }
        let (mouseType, cgButton): (CGEventType, CGMouseButton) = switch draggedButton {
        case .left: (.leftMouseDragged, .left)
        case .right: (.rightMouseDragged, .right)
        default: (.mouseMoved, .left)
        }
        let event = CGEvent(
            mouseEventSource: CGEventSource(stateID: .hidSystemState),
            mouseType: mouseType,
            mouseCursorPosition: next,
            mouseButton: cgButton
        )
        event?.setDoubleValueField(.mouseEventDeltaX, value: realDX)
        event?.setDoubleValueField(.mouseEventDeltaY, value: realDY)
        event?.post(tap: .cghidEventTap)
    }

    public func scrollDelta(dx: Double, dy: Double, phase: PadScrollPhase = .changed) {
        let event = CGEvent(
            scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(dy.rounded()),
            wheel2: Int32(dx.rounded()),
            wheel3: 0
        )
        let cgPhase: Int64 = switch phase {
        case .began: 1
        case .changed: 2
        case .ended: 4
        }
        event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: cgPhase)
        event?.post(tap: .cghidEventTap)
    }

    public func mouseButton(button: PadMouseButton, isDown: Bool) {
        let alreadyHeld = heldButtonsLock.withLock { heldButtons.contains(button) }
        // Ignore duplicate mouse-down heartbeats used to renew the server's held-drag lease.
        if isDown && alreadyHeld { return }
        if !isDown && !alreadyHeld { return }

        let at = CGEvent(source: nil)?.location ?? .zero
        let (downType, upType, cgButton) = cgMouseSpec(for: button)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: isDown ? downType : upType,
            mouseCursorPosition: at,
            mouseButton: cgButton
        ) else {
            // Retain unresolved held state when mouse-up construction fails so later cleanup retries it.
            return
        }
        event.post(tap: .cghidEventTap)
        heldButtonsLock.withLock {
            if isDown {
                heldButtons.insert(button)
            } else {
                heldButtons.remove(button)
            }
        }
    }

    public func mouseClick(button: PadMouseButton) {
        let at = CGEvent(source: nil)?.location ?? .zero
        let (downType, upType, cgButton) = cgMouseSpec(for: button)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let downEvent = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: at, mouseButton: cgButton),
              let upEvent = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: at, mouseButton: cgButton) else {
            return
        }
        downEvent.post(tap: .cghidEventTap)
        usleep(18_000)
        upEvent.post(tap: .cghidEventTap)
    }

    @discardableResult
    public func activateApplication(bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let outcome = runOnMainSync { () -> (activated: Bool, pid: pid_t)? in
            let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: trimmed)
            guard let app = candidates.first(where: { $0.activationPolicy == .regular && !$0.isTerminated })
                ?? candidates.first(where: { !$0.isTerminated }) else { return nil }
            if app.isHidden {
                app.unhide()
            }
            let activated = app.activate(options: [])
                || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            return (activated, app.processIdentifier)
        }
        guard let outcome else { return false }
        let pid = outcome.pid
        let recovery = accessibilityProvider() ? recoverWindows(for: pid) : WindowRecovery.none
        guard !outcome.activated || recovery == .reopen else { return true }

        // Activation alone does not send a reopen event to a resident app.
        return runOnMainSync {
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == trimmed, !app.isTerminated,
                  let url = app.bundleURL else { return false }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
            return true
        }
    }

    enum WindowRecovery {
        case none, restoreFirst, reopen

        init<Window>(windows: [Window]?, isMinimized: (Window) -> Bool?) {
            // An unavailable window list is not evidence that the app has no windows.
            guard let windows else {
                self = .none
                return
            }
            if windows.isEmpty {
                self = .reopen
            } else {
                self = windows.allSatisfy { isMinimized($0) == true } ? .restoreFirst : .none
            }
        }
    }

    private func recoverWindows(for pid: pid_t) -> WindowRecovery {
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        let windows = status == .success ? value as? [AXUIElement] : nil
        let recovery = WindowRecovery(windows: windows) { window in
            var minimized: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized) == .success
            else { return nil }
            return minimized as? Bool
        }
        if recovery == .restoreFirst, let target = windows?.first {
            AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        }
        return recovery
    }

    private func windowMetadata(for windowID: UInt32) -> (frame: CGRect, title: String?)? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }
        let title = (info[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (frame, title?.isEmpty == false ? title : nil)
    }

    private func isWindowUnoccluded(windowID: UInt32, at point: CGPoint) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.05 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.contains(point) else {
                continue
            }
            guard let candidateID = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else {
                continue
            }
            return candidateID == windowID
        }
        return false
    }

    private func framesApproximatelyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 6) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }

    private func raiseMatchingAXWindow(targetWindowID: UInt32, for pid: pid_t, at point: CGPoint) -> Bool {
        guard let expected = windowMetadata(for: targetWindowID) else {
            return false
        }
        if isWindowUnoccluded(windowID: targetWindowID, at: point) {
            return true
        }
        let appElement = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else {
            return false
        }
        for window in windows {
            var posValue: CFTypeRef?
            var sizeValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
                  AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
                  let posAX = posValue, CFGetTypeID(posAX) == AXValueGetTypeID(),
                  let sizeAX = sizeValue, CFGetTypeID(sizeAX) == AXValueGetTypeID() else {
                continue
            }
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(posAX as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(sizeAX as! AXValue, .cgSize, &size) else {
                continue
            }
            let frame = CGRect(origin: origin, size: size)
            guard framesApproximatelyEqual(frame, expected.frame) else {
                continue
            }
            if let expectedTitle = expected.title {
                var titleValue: CFTypeRef?
                let axTitle = (AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success
                    ? (titleValue as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    : nil)
                guard axTitle == expectedTitle else { continue }
            }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            usleep(25_000)
            return isWindowUnoccluded(windowID: targetWindowID, at: point)
        }
        return false
    }

    private func ensureApplicationFrontmostIfNeeded(
        _ bundleID: String?,
        near globalPoint: CGPoint,
        targetWindowID: UInt32?
    ) -> Bool {
        guard let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return true
        }
        let outcome = runOnMainSync { () -> (ok: Bool, didActivate: Bool, pid: pid_t?) in
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: trimmed).first else {
                return (false, false, nil)
            }
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == trimmed {
                return (true, false, app.processIdentifier)
            }
            if app.isHidden {
                app.unhide()
            }
            let activated = app.activate(options: [])
            let isNowFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == trimmed
            return (activated || isNowFront, true, app.processIdentifier)
        }
        guard outcome.ok else { return false }
        if outcome.didActivate {
            usleep(40_000)
        }
        if let pid = outcome.pid, let targetWindowID {
            return raiseMatchingAXWindow(targetWindowID: targetWindowID, for: pid, at: globalPoint)
        }
        return true
    }

    @discardableResult
    public func liveViewPointer(
        at globalPoint: CGPoint,
        action: PadLiveViewPointerAction,
        targetBundleID: String?,
        targetWindowID: UInt32? = nil
    ) -> Bool {
        guard accessibilityProvider() else { return false }
        let clamped = clampToActiveDisplays(globalPoint)
        // Always deliver mouse-up releases even if the target app vanished mid-drag.
        if action != .move && action != .leftUp {
            guard ensureApplicationFrontmostIfNeeded(targetBundleID, near: clamped, targetWindowID: targetWindowID) else {
                return false
            }
        }
        let source = CGEventSource(stateID: .hidSystemState)
        switch action {
        case .move:
            guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            event.post(tap: .cghidEventTap)
            return true
        case .leftClick:
            guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: clamped, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
            usleep(18_000)
            up.post(tap: .cghidEventTap)
            return true
        case .doubleClick:
            guard let down1 = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: clamped, mouseButton: .left),
                  let up1 = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: clamped, mouseButton: .left),
                  let down2 = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: clamped, mouseButton: .left),
                  let up2 = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            down1.setIntegerValueField(.mouseEventClickState, value: 1)
            up1.setIntegerValueField(.mouseEventClickState, value: 1)
            down2.setIntegerValueField(.mouseEventClickState, value: 2)
            up2.setIntegerValueField(.mouseEventClickState, value: 2)
            down1.post(tap: .cghidEventTap)
            usleep(15_000)
            up1.post(tap: .cghidEventTap)
            usleep(30_000)
            down2.post(tap: .cghidEventTap)
            usleep(15_000)
            up2.post(tap: .cghidEventTap)
            return true
        case .rightClick:
            guard let down = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: clamped, mouseButton: .right),
                  let up = CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: clamped, mouseButton: .right) else {
                return false
            }
            down.post(tap: .cghidEventTap)
            usleep(18_000)
            up.post(tap: .cghidEventTap)
            return true
        case .leftDown:
            guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            down.post(tap: .cghidEventTap)
            heldButtonsLock.withLock { _ = heldButtons.insert(.left) }
            return true
        case .leftDrag:
            guard let drag = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            drag.post(tap: .cghidEventTap)
            return true
        case .leftUp:
            guard let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: clamped, mouseButton: .left) else {
                return false
            }
            up.post(tap: .cghidEventTap)
            heldButtonsLock.withLock { _ = heldButtons.remove(.left) }
            return true
        }
    }

    @discardableResult
    public func liveViewScroll(
        at globalPoint: CGPoint,
        dx: Double,
        dy: Double,
        phase: PadScrollPhase,
        targetBundleID: String?,
        targetWindowID: UInt32? = nil
    ) -> Bool {
        guard accessibilityProvider() else { return false }
        let clamped = clampToActiveDisplays(globalPoint)
        guard ensureApplicationFrontmostIfNeeded(targetBundleID, near: clamped, targetWindowID: targetWindowID) else {
            return false
        }
        let source = CGEventSource(stateID: .hidSystemState)
        if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: clamped, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(dy.rounded()),
            wheel2: Int32(dx.rounded()),
            wheel3: 0
        ) else {
            return false
        }
        let cgPhase: Int64 = switch phase {
        case .began: 1
        case .changed: 2
        case .ended: 4
        }
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: cgPhase)
        event.post(tap: .cghidEventTap)
        return true
    }

    private func cgMouseSpec(for button: PadMouseButton) -> (CGEventType, CGEventType, CGMouseButton) {
        switch button {
        case .left: (.leftMouseDown, .leftMouseUp, .left)
        case .right: (.rightMouseDown, .rightMouseUp, .right)
        case .middle: (.otherMouseDown, .otherMouseUp, .center)
        }
    }

    private func clampToActiveDisplays(_ point: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return point
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return point
        }
        var bestPoint = point
        var bestDistanceSq = Double.infinity
        for id in displays.prefix(Int(displayCount)) {
            let bounds = CGDisplayBounds(id)
            guard !bounds.isNull, !bounds.isEmpty else { continue }
            if bounds.contains(point) {
                return point
            }
            let clamped = CGPoint(
                x: min(max(point.x, bounds.minX), max(bounds.minX, bounds.maxX - 1)),
                y: min(max(point.y, bounds.minY), max(bounds.minY, bounds.maxY - 1))
            )
            let dx = Double(clamped.x - point.x)
            let dy = Double(clamped.y - point.y)
            let distanceSq = dx * dx + dy * dy
            if distanceSq < bestDistanceSq {
                bestDistanceSq = distanceSq
                bestPoint = clamped
            }
        }
        return bestPoint
    }

    private static func defaultBuildEvent(_ spec: PadKeyboardEventSpec) -> CGEvent? {
        let source = CGEventSource(stateID: .hidSystemState)
        switch spec {
        case let .flagsChanged(keyCode, flagsRawValue, _):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) else {
                return nil
            }
            event.type = .flagsChanged
            event.flags = CGEventFlags(rawValue: flagsRawValue)
            return event
        case let .keyDown(keyCode, flagsRawValue, _):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) else {
                return nil
            }
            event.flags = CGEventFlags(rawValue: flagsRawValue)
            return event
        case let .keyUp(keyCode, flagsRawValue, _):
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
                return nil
            }
            event.flags = CGEventFlags(rawValue: flagsRawValue)
            return event
        case let .systemDefinedKey(keyType, isDown, _):
            let stateFlag: Int = isDown ? 0x0A : 0x0B
            let modifierFlags = NSEvent.ModifierFlags(rawValue: UInt(stateFlag << 8))
            let data1 = (Int(keyType) << 16) | (stateFlag << 8)
            return NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: modifierFlags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent
        }
    }

    private func modifierTransitionSpecs(modifiers: PadModifierFlags, isDown: Bool) -> [PadKeyboardEventSpec] {
        let pairs: [(PadModifierFlags, PadKeyCode, CGEventFlags)] = [
            (.secondaryFn, .secondaryFn, .maskSecondaryFn),
            (.control, .control, .maskControl),
            (.option, .option, .maskAlternate),
            (.shift, .leftShift, .maskShift),
            (.command, .command, .maskCommand),
        ]
        var activeFlags: CGEventFlags = isDown ? [] : cgFlags(for: modifiers)
        let sequence = isDown ? pairs : pairs.reversed()
        var specs: [PadKeyboardEventSpec] = []
        for (mod, code, flag) in sequence where modifiers.contains(mod) {
            if isDown {
                activeFlags.insert(flag)
            } else {
                activeFlags.remove(flag)
            }
            specs.append(.flagsChanged(keyCode: code.rawValue, flagsRawValue: activeFlags.rawValue, delayAfterUs: 0))
        }
        return specs
    }

    private func eventFlags(for keyCode: PadKeyCode, modifiers: PadModifierFlags) -> CGEventFlags {
        var flags = cgFlags(for: modifiers)
        switch keyCode {
        case .f5, .f6:
            flags.insert(.maskSecondaryFn)
        default:
            break
        }
        return flags
    }

    private func cgFlags(for modifiers: PadModifierFlags) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.secondaryFn) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    private func cgModifierFlag(for keyCode: PadKeyCode) -> CGEventFlags? {
        switch keyCode {
        case .command: return .maskCommand
        case .leftShift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .secondaryFn: return .maskSecondaryFn
        default: return nil
        }
    }
}

private extension PadKeyboardEventSpec {
    var delayAfterUs: useconds_t {
        switch self {
        case let .flagsChanged(_, _, d),
             let .keyDown(_, _, d),
             let .keyUp(_, _, d),
             let .systemDefinedKey(_, _, d):
            return d
        }
    }

    func withDelay(_ delay: useconds_t) -> PadKeyboardEventSpec {
        switch self {
        case let .flagsChanged(keyCode, flagsRawValue, _):
            return .flagsChanged(keyCode: keyCode, flagsRawValue: flagsRawValue, delayAfterUs: delay)
        case let .keyDown(keyCode, flagsRawValue, _):
            return .keyDown(keyCode: keyCode, flagsRawValue: flagsRawValue, delayAfterUs: delay)
        case let .keyUp(keyCode, flagsRawValue, _):
            return .keyUp(keyCode: keyCode, flagsRawValue: flagsRawValue, delayAfterUs: delay)
        case let .systemDefinedKey(keyType, isDown, _):
            return .systemDefinedKey(keyType: keyType, isDown: isDown, delayAfterUs: delay)
        }
    }
}
#endif
