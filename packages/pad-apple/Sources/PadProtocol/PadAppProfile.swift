import Foundation

/// A built-in shortcut chip shown in the horizontal strip above the macro deck.
public struct PadStripShortcut: Identifiable, Equatable, Sendable {
    public let id: String
    public let shortcut: PadShortcut
    public let sensitive: Bool

    public init(
        id: String,
        title: String,
        key: PadKeyCode,
        modifiers: PadModifierFlags,
        sensitive: Bool = false
    ) {
        self.id = id
        self.shortcut = PadShortcut(title: title, key: key, modifiers: modifiers)
        self.sensitive = sensitive
    }

    public var title: String { shortcut.title }
    public var legend: String { shortcut.legend }

    public func command(extendedKeys: Bool) -> PadCommand? {
        shortcut.command(extendedKeys: extendedKeys)
    }
}

/// Declarative foreground-app shortcut profile shared across deck and quick strip UI.
public struct PadAppProfile: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case standard
        case terminal
        case codex
        case paseo
        case antigravity
    }

    public let kind: Kind
    public let statusHint: String?
    public let stripShortcuts: [PadStripShortcut]

    public var id: String { kind.rawValue }
    public var isTerminal: Bool { kind == .terminal }

    public init(kind: Kind, statusHint: String? = nil, stripShortcuts: [PadStripShortcut]) {
        self.kind = kind
        self.statusHint = statusHint
        self.stripShortcuts = stripShortcuts
    }

    public static let appSwitch = PadStripShortcut(
        id: "app-switch",
        title: "切换应用",
        key: .tab,
        modifiers: .command
    )

    private static let prevTab = PadStripShortcut(
        id: "prev-tab",
        title: "上一标签",
        key: .tab,
        modifiers: [.control, .shift]
    )

    private static let nextTab = PadStripShortcut(
        id: "next-tab",
        title: "下一标签",
        key: .tab,
        modifiers: .control
    )

    public static let standard = PadAppProfile(
        kind: .standard,
        statusHint: nil,
        stripShortcuts: [prevTab, nextTab]
    )

    public static let terminal = PadAppProfile(
        kind: .terminal,
        statusHint: "终端模式",
        stripShortcuts: [prevTab, nextTab]
    )

    public static let paseo = PadAppProfile(
        kind: .paseo,
        stripShortcuts: [
            PadStripShortcut(id: "paseo-prev", title: "上一会话", key: .leftBracket, modifiers: .command),
            PadStripShortcut(id: "paseo-next", title: "下一会话", key: .rightBracket, modifiers: .command),
            PadStripShortcut(id: "prev-tab", title: "上一标签", key: .leftBracket, modifiers: [.command, .shift]),
            PadStripShortcut(id: "next-tab", title: "下一标签", key: .rightBracket, modifiers: [.command, .shift]),
            PadStripShortcut(id: "paseo-recent", title: "最近会话", key: .tab, modifiers: .control),
        ]
    )

    public static let codexBundleID = "com.openai.codex"

    /// Create fresh identities so saved presets can be edited independently.
    public static var codexChatPresets: [PadShortcut] {
        let numbers: [PadKeyCode] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine]
        return numbers.enumerated().map { index, key in
            PadShortcut(title: "会话 \(index + 1)", key: key, modifiers: .command,
                        appBundleID: codexBundleID, appName: "Codex")
        }
    }

    public static var codexRecentPresets: [PadShortcut] {
        codexChatPresets.prefix(6).enumerated().map { index, preset in
            PadShortcut(title: "最近 \(index + 1)", key: preset.key, modifiers: [.option, .command],
                        appBundleID: codexBundleID, appName: "Codex")
        }
    }

    public static let codex = PadAppProfile(
        kind: .codex,
        statusHint: nil,
        stripShortcuts: [
            PadStripShortcut(id: "prev-chat", title: "上一标签", key: .tab, modifiers: [.control, .shift]),
            PadStripShortcut(id: "next-chat", title: "下一标签", key: .tab, modifiers: .control),
            PadStripShortcut(id: "new-chat", title: "新建会话", key: .n, modifiers: .command),
            PadStripShortcut(id: "recent-chat", title: "最近会话", key: .two, modifiers: [.command, .option]),
            PadStripShortcut(id: "history-back", title: "后退", key: .leftBracket, modifiers: .command),
            PadStripShortcut(id: "history-forward", title: "前进", key: .rightBracket, modifiers: .command),
            PadStripShortcut(id: "attention-chat", title: "待处理会话", key: .a, modifiers: [.command, .option]),
            PadStripShortcut(id: "search-chat", title: "搜索会话", key: .k, modifiers: .command),
        ]
    )

    public static let antigravity = PadAppProfile(
        kind: .antigravity,
        statusHint: nil,
        stripShortcuts: [
            PadStripShortcut(id: "prev-chat", title: "上一会话", key: .upArrow, modifiers: .option),
            PadStripShortcut(id: "next-chat", title: "下一会话", key: .downArrow, modifiers: .option),
            PadStripShortcut(id: "new-chat", title: "新建会话", key: .n, modifiers: .command),
            PadStripShortcut(id: "search-chat", title: "搜索会话", key: .k, modifiers: .command),
            PadStripShortcut(id: "archive-chat", title: "归档会话", key: .a, modifiers: [.command, .option], sensitive: true),
        ]
    )

    /// Resolves the built-in profile matching the active macOS application.
    public static func resolve(frontmostAppName name: String?, bundleIdentifier: String?) -> PadAppProfile {
        let normalizedBundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let normalizedName = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        if normalizedBundleID == "com.google.antigravity" || normalizedBundleID.hasPrefix("com.google.antigravity.") {
            return .antigravity
        }
        if normalizedBundleID == "sh.paseo.desktop" || (normalizedBundleID.isEmpty && normalizedName == "paseo") {
            return .paseo
        }
        if normalizedBundleID == codexBundleID {
            return .codex
        }
        if PadDeckProfile.isTerminalApp(name: name, bundleIdentifier: bundleIdentifier) {
            return .terminal
        }
        if normalizedBundleID.isEmpty {
            if normalizedName == "antigravity" {
                return .antigravity
            }
            if normalizedName == "codex" {
                return .codex
            }
        }
        return .standard
    }

    public var deck: [PadDeckButton] {
        guard isTerminal else {
            return PadDeckProfile.vibeCodingDefault
        }
        return PadDeckProfile.terminalDeck
    }

    /// Filters user-defined shortcuts to valid items applicable to the frontmost Mac app.
    public static func matchingShortcuts(_ shortcuts: [PadShortcut], frontmostBundleID: String?) -> [PadShortcut] {
        shortcuts.filter { $0.isValid && $0.applies(toFrontmostBundleID: frontmostBundleID) }
    }
}
