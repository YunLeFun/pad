import Foundation

/// Cross-platform icon color palette preference shared between iOS and macOS.
public enum PadActionPalette: String, CaseIterable, Codable, Sendable {
    case colorful
    case monochrome
    case minimal

    public static let storageKey = "yunpad.actionPalette"

    public var title: String {
        switch self {
        case .colorful: "多彩"
        case .monochrome: "单色"
        case .minimal: "极简"
        }
    }

    public var subtitle: String {
        switch self {
        case .colorful: "多彩按功能区分图标，单色跟随主题色，极简使用黑白灰。"
        case .monochrome: "所有功能图标统一跟随主题色。"
        case .minimal: "所有功能图标统一使用黑白灰。"
        }
    }
}

/// Platform-neutral semantic color token resolved into SwiftUI colors on each platform.
public enum PadActionColorToken: Equatable, Hashable, Sendable {
    case blue
    case teal
    case indigo
    case orange
    case red
    case green
    case pink
    case purple
    case gray
    case accent
    case primary
    case hex(UInt32)

    public static let presetIDs: [(id: String, name: String, token: PadActionColorToken)] = [
        ("indigo", "靛蓝", .indigo),
        ("blue", "蓝色", .blue),
        ("teal", "青色", .teal),
        ("green", "绿色", .green),
        ("orange", "橙色", .orange),
        ("red", "红色", .red),
        ("pink", "粉色", .pink),
        ("purple", "紫色", .purple),
        ("gray", "灰色", .gray),
    ]

    /// Parses a `#RRGGBB` hex string or preset color identifier, defaulting to `.indigo`.
    public static func from(colorID: String?) -> PadActionColorToken {
        if let colorID, colorID.hasPrefix("#"), colorID.count == 7,
           let rgb = UInt32(colorID.dropFirst(), radix: 16) {
            return .hex(rgb)
        }
        return presetIDs.first { $0.id == colorID }?.token ?? .indigo
    }

    /// Semantic category color aligned across iOS and macOS macro decks.
    public static func categoryColor(for actionID: String) -> PadActionColorToken {
        switch actionID {
        case "interrupt", "close-tab":
            .red
        case "paste", "copy", "cut", "redo", "undo-voice", "clear-line":
            .teal
        case "bare-shift", "shift-return", "spotlight", "tab", "shift-tab", "lock-screen":
            .indigo
        case "find", "save", "archive-chat":
            .orange
        case "escape":
            .blue
        case "voice-f6", "return", "smart-confirm":
            .accent
        default:
            .blue
        }
    }

    /// Resolves this token under the active palette preference.
    public func resolved(for palette: PadActionPalette) -> PadActionColorToken {
        switch palette {
        case .colorful: self
        case .monochrome: .accent
        case .minimal: .primary
        }
    }
}

/// Shared symbol, caption, and legend mapping for deck and strip items.
public enum PadActionVisuals {
    public static let presetSymbols: [(id: String, name: String)] = [
        ("command", "命令"), ("star.fill", "星标"), ("bolt.fill", "闪电"),
        ("heart.fill", "爱心"), ("bookmark.fill", "书签"), ("flag.fill", "旗帜"),
        ("keyboard", "键盘"), ("terminal", "终端"), ("chevron.left.forwardslash.chevron.right", "代码"),
        ("bubble.left.fill", "会话"), ("square.and.pencil", "编辑"), ("doc.on.doc", "复制"),
        ("folder.fill", "文件夹"), ("photo", "图片"), ("camera.fill", "相机"),
        ("play.fill", "播放"), ("music.note", "音乐"), ("mic.fill", "麦克风"),
        ("globe", "网络"), ("magnifyingglass", "搜索"), ("paperplane.fill", "发送"),
        ("arrow.clockwise", "刷新"), ("gearshape.fill", "设置"), ("moon.fill", "月亮"),
    ]

    /// Returns a trimmed non-empty SF Symbol name, falling back safely when blank.
    public static func validSymbol(_ symbol: String?, fallback: String = "command") -> String {
        guard let trimmed = symbol?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return fallback
        }
        return trimmed
    }

    public static func stripSymbol(for itemID: String) -> String {
        switch itemID {
        case "prev-chat", "paseo-prev": "arrow.left"
        case "next-chat", "paseo-next": "arrow.right"
        case "prev-tab": "chevron.left"
        case "next-tab": "chevron.right"
        case "recent-chat", "paseo-recent": "clock.arrow.circlepath"
        case "new-chat": "square.and.pencil"
        case "search-chat": "magnifyingglass"
        case "archive-chat": "archivebox"
        case "smart-confirm": "checkmark.circle"
        case "attention-chat": "bell"
        case "history-back": "arrow.uturn.left"
        case "history-forward": "arrow.uturn.right"
        case PadAppProfile.appSwitch.id: "rectangle.on.rectangle"
        case PadStripItem.focusButton.id: PadStripItem.focusButton.systemImage
        default: "command"
        }
    }

    public static func stripColor(for itemID: String, customColorID: String? = nil) -> PadActionColorToken {
        if itemID.hasPrefix("custom-") {
            return PadActionColorToken.from(colorID: customColorID)
        }
        switch itemID {
        case "archive-chat":
            return .orange
        default:
            return .accent
        }
    }

    public static func shortCaption(for button: PadDeckButton) -> String {
        switch button.id {
        case "voice-f6": "语音输入"
        case "return": "回车发送"
        case "undo-voice": "撤回"
        case "clear-line": "清空行"
        case "bare-shift": "中/英"
        case "shift-tab": "切模式"
        case "tab": "补全"
        case "escape": "取消"
        default: button.title
        }
    }

    public static func keyLegend(for button: PadDeckButton) -> String {
        switch button.id {
        case "tab": "⇥ Tab"
        case "shift-tab": "⇧⇥"
        default: button.subtitle
        }
    }

    public static func isWindowsBundleID(_ bundleID: String?) -> Bool {
        let normalized = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return normalized.hasPrefix("win:") || normalized.hasPrefix("windows.")
    }

    /// Converts macOS modifier glyphs (`⌘`, `⌃`, `⌥`, `⇧`) into Windows legends when connected to Windows.
    public static func adaptedLegend(_ legend: String, isWindows: Bool) -> String {
        guard isWindows, !legend.isEmpty else { return legend }
        switch legend {
        case "⌃⌘Q": return "Win+L"
        case "⌘Space", "⌘␣": return "Win"
        case "⌘Tab": return "Alt+Tab"
        case "⇧⌘Tab", "⌘⇧Tab": return "Alt+Shift+Tab"
        case "⌘Q": return "Alt+F4"
        default: break
        }
        var hasCtrl = false
        var hasAlt = false
        var hasShift = false
        var rest = ""
        for ch in legend {
            switch ch {
            case "⌘", "⌃": hasCtrl = true
            case "⌥": hasAlt = true
            case "⇧": hasShift = true
            default: rest.append(ch)
            }
        }
        guard hasCtrl || hasAlt || hasShift else { return legend }
        var parts: [String] = []
        if hasCtrl { parts.append("Ctrl") }
        if hasAlt { parts.append("Alt") }
        if hasShift { parts.append("Shift") }
        let key = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { parts.append(key) }
        return parts.joined(separator: "+")
    }

    public static func keyLegend(for button: PadDeckButton, isWindows: Bool) -> String {
        adaptedLegend(keyLegend(for: button), isWindows: isWindows)
    }
}

/// Platform-neutral catalog entry combining a deck command with its visual color token.
public struct PadActionCatalogItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let button: PadDeckButton
    public let colorToken: PadActionColorToken
    public let supported: Bool

    public init(
        _ button: PadDeckButton,
        colorToken: PadActionColorToken? = nil,
        slot: String? = nil,
        supported: Bool = true
    ) {
        self.id = slot ?? button.id
        self.button = button
        self.colorToken = colorToken ?? PadActionColorToken.categoryColor(for: button.id)
        self.supported = supported
    }
}

/// Builds the unified main-panel and extra action catalog for a foreground app profile.
public enum PadActionCatalog {
    public static func extraActions(
        profile: PadAppProfile,
        extendedKeys: Bool,
        bundleID: String?,
        shortcuts: [PadShortcut]
    ) -> [PadActionCatalogItem] {
        let deck = profile.deck + [
            PadDeckProfile.copy,
            PadDeckProfile.paste,
            PadDeckButton(
                id: "shift-return",
                title: "Shift + 回车",
                subtitle: "⇧↩",
                systemImage: "return",
                command: .keyTap(keyCode: .returnKey, modifiers: [.shift], emitModifierFlagsChanged: true)
            ),
        ]

        func chord(
            _ id: String,
            _ title: String,
            _ symbol: String,
            _ key: PadKeyCode,
            _ modifiers: PadModifierFlags = .command,
            sensitive: Bool = false
        ) -> PadActionCatalogItem {
            let shortcut = PadShortcut(title: title, key: key, modifiers: modifiers)
            let button = PadDeckButton(
                id: id,
                title: shortcut.title,
                subtitle: shortcut.legend,
                systemImage: symbol,
                command: .keyTap(keyCode: shortcut.key, modifiers: shortcut.modifiers, emitModifierFlagsChanged: true),
                style: sensitive ? .destructive : .standard
            )
            return PadActionCatalogItem(button, supported: shortcut.command(extendedKeys: extendedKeys) != nil)
        }

        var items: [PadActionCatalogItem] = [PadActionCatalogItem(PadDeckProfile.paste)]
        for id in ["shift-tab", "bare-shift", "shift-return"] {
            if let button = deck.first(where: { $0.id == id }) {
                items.append(PadActionCatalogItem(button))
            }
        }
        items += [
            PadActionCatalogItem(
                PadDeckProfile.cut,
                supported: PadDeckProfile.isSupported(PadDeckProfile.cut, extendedKeys: extendedKeys)
            ),
            PadActionCatalogItem(
                PadDeckProfile.redo,
                supported: PadDeckProfile.isSupported(PadDeckProfile.redo, extendedKeys: extendedKeys)
            ),
            chord("find", "查找", "magnifyingglass", .f),
            chord("save", "保存", "square.and.arrow.down", .s),
            chord("new-chat", "新建会话", "square.and.pencil", .n),
            chord("new-tab", "新建标签", "plus.square.on.square", .t),
            chord("restore-tab", "恢复标签", "clock.arrow.circlepath", .t, [.command, .shift]),
            PadActionCatalogItem(
                PadDeckProfile.closeTab,
                supported: PadDeckProfile.isSupported(PadDeckProfile.closeTab, extendedKeys: extendedKeys)
            ),
            chord("spotlight", "聚焦搜索", "sparkle.magnifyingglass", .space),
        ]
        for zoomID in ["zoom-in", "zoom-out"] {
            if let button = deck.first(where: { $0.id == zoomID }) {
                items.append(PadActionCatalogItem(button))
            }
        }
        if bundleID?.lowercased() == PadAppProfile.codexBundleID {
            items.append(PadActionCatalogItem(PadStripItem.focusButton))
        }
        if let alternate = deck.first(where: { $0.id == (profile.isTerminal ? "escape" : "interrupt") }) {
            items.append(PadActionCatalogItem(alternate, slot: "context-key"))
        }
        items += PadAppProfile.matchingShortcuts(shortcuts, frontmostBundleID: bundleID).map { shortcut in
            let symbol = (shortcut.iconID?.isEmpty == false) ? shortcut.iconID! : "command"
            let button = PadDeckButton(
                id: "custom-\(shortcut.id.uuidString)",
                title: shortcut.title,
                subtitle: shortcut.legend,
                systemImage: symbol,
                command: .keyTap(keyCode: shortcut.key, modifiers: shortcut.modifiers, emitModifierFlagsChanged: true),
                style: .destructive
            )
            return PadActionCatalogItem(
                button,
                colorToken: PadActionColorToken.from(colorID: shortcut.colorID),
                supported: shortcut.command(extendedKeys: extendedKeys) != nil
            )
        }
        return items
    }

    public static func mainPanel(
        profile: PadAppProfile,
        extendedKeys: Bool,
        bundleID: String?,
        shortcuts: [PadShortcut]
    ) -> [PadActionCatalogItem] {
        let deck = profile.deck + [
            PadDeckProfile.copy,
            PadDeckProfile.paste,
            PadDeckButton(
                id: "shift-return",
                title: "Shift + 回车",
                subtitle: "⇧↩",
                systemImage: "return",
                command: .keyTap(keyCode: .returnKey, modifiers: [.shift], emitModifierFlagsChanged: true)
            ),
        ]
        let primary = PadMainPanel.defaults.compactMap { slot -> PadActionCatalogItem? in
            let id = switch slot {
            case "escape" where profile.isTerminal: "interrupt"
            case "undo-voice" where profile.isTerminal: "clear-line"
            default: slot
            }
            guard let button = deck.first(where: { $0.id == id }) else { return nil }
            return PadActionCatalogItem(button, slot: slot)
        }
        return primary + extraActions(
            profile: profile,
            extendedKeys: extendedKeys,
            bundleID: bundleID,
            shortcuts: shortcuts
        )
    }
}
