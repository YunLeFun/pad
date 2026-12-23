import Foundation

/// Preference data only. Commands are always resolved from the current catalog.
public struct PadActionLayout: Codable, Equatable, Sendable {
    public var order: [String]
    public var hidden: Set<String>

    public init(order: [String] = [], hidden: Set<String> = []) {
        self.order = order
        self.hidden = hidden
    }

    /// Preserve user order across app updates, app switches and shortcut edits.
    public func resolved(available: [String]) -> Self {
        var remaining = Set(available)
        let items = (order + available).filter { remaining.remove($0) != nil }
        return Self(order: items, hidden: hidden.intersection(items))
    }

    public var visible: [String] {
        order.filter { !hidden.contains($0) }
    }

    /// Merges edits made while only a subset of actions is active, preserving order and visibility for inactive known IDs.
    public func merging(active: Self, activeIDs: Set<String>, knownIDs: Set<String>) -> Self {
        var seen = Set<String>()
        var mergedOrder: [String] = []
        for id in active.order where seen.insert(id).inserted {
            mergedOrder.append(id)
        }
        for id in order where knownIDs.contains(id) && !activeIDs.contains(id) && seen.insert(id).inserted {
            mergedOrder.append(id)
        }
        let preservedHidden = hidden.filter { knownIDs.contains($0) && !activeIDs.contains($0) }
        return Self(order: mergedOrder, hidden: active.hidden.union(preservedHidden))
    }
}

/// Group the already resolved IDs, leaving the stored order and visibility intact.
public enum PadActionCategory: String, Sendable {
    case editing, input, tabs, system, custom

    public init(actionID: String) {
        switch actionID {
        case "paste", "cut", "redo", "find", "save": self = .editing
        case "new-chat", "new-tab", "restore-tab", "close-tab", "focus-composer": self = .tabs
        case "spotlight": self = .input
        case "lock-screen", "sleep-display", "sleep-mac", "wake-display": self = .system
        default: self = actionID.hasPrefix("custom-") ? .custom : .input
        }
    }

    public struct Group: Identifiable, Equatable, Sendable {
        public let id: PadActionCategory
        public fileprivate(set) var items: [String]
    }

    /// The first visible key determines each group's position.
    public static func groups(for ids: [String]) -> [Group] {
        var groups: [Group] = []
        for id in ids {
            let category = Self(actionID: id)
            if let index = groups.firstIndex(where: { $0.id == category }) {
                groups[index].items.append(id)
            } else {
                groups.append(Group(id: category, items: [id]))
            }
        }
        return groups
    }
}

public enum PadTouchpadTool: String, CaseIterable, Sendable {
    case liveView, capture, airMouse

    public static let ids = allCases.map(\.rawValue)
    public static let defaults = PadActionLayout(order: ids, hidden: [capture.rawValue, airMouse.rawValue])
}

/// Preferred layout style inside iOS Minimal Mode.
public enum PadMinimalStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case touchpad
    case largeButtons

    public static let enabledStorageKey = "yunpad.minimalMode"
    public static let styleStorageKey = "yunpad.minimalStyle"
    public static let touchpadHeightRatioStorageKey = "yunpad.minimalTouchpadHeightRatio"
    public static let touchpadWidthRatioStorageKey = "yunpad.minimalTouchpadWidthRatio"
    public static let defaultTouchpadHeightRatio = 0.64
    public static let defaultTouchpadWidthRatio = 0.56
    public static let touchpadHeightRatioRange: ClosedRange<Double> = 0.34...0.78
    public static let touchpadWidthRatioRange: ClosedRange<Double> = 0.38...0.72

    public var id: String { rawValue }

    public var toggled: Self {
        self == .touchpad ? .largeButtons : .touchpad
    }

    public static func resolve(storedRawValue: String?) -> Self {
        storedRawValue.flatMap(Self.init(rawValue:)) ?? .touchpad
    }

    public static func clampedTouchpadRatio(_ value: Double, split: Bool) -> Double {
        let range = split ? touchpadWidthRatioRange : touchpadHeightRatioRange
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

/// Pure layout math for Minimal Mode's resizable touchpad/dock split.
public struct PadMinimalTouchpadSizing: Equatable, Sendable {
    public let minExtent: Double
    public let maxExtent: Double
    public let committedExtent: Double
    public let currentExtent: Double
    public let canResize: Bool

    public static func resolvePortrait(
        contentHeight: Double,
        minDockHeight: Double,
        gap: Double,
        savedRatio: Double,
        dragOffset: Double
    ) -> Self {
        let minExtent = max(140, contentHeight * PadMinimalStyle.touchpadHeightRatioRange.lowerBound)
        let availableMax = min(
            contentHeight * PadMinimalStyle.touchpadHeightRatioRange.upperBound,
            contentHeight - minDockHeight - gap
        )
        let maxExtent = max(minExtent, availableMax)
        let canResize = availableMax > minExtent + 8
        let rawSaved = PadMinimalStyle.clampedTouchpadRatio(savedRatio, split: false) * contentHeight
        let committed = min(maxExtent, max(minExtent, rawSaved))
        let current = min(maxExtent, max(minExtent, committed + dragOffset))
        return Self(
            minExtent: minExtent,
            maxExtent: maxExtent,
            committedExtent: committed,
            currentExtent: current,
            canResize: canResize
        )
    }

    public static func resolveSplit(
        contentWidth: Double,
        savedRatio: Double,
        dragOffset: Double,
        maxDefaultDockWidth: Double = 420
    ) -> Self {
        let minExtent = max(220, contentWidth * PadMinimalStyle.touchpadWidthRatioRange.lowerBound)
        let availableMax = min(
            contentWidth * PadMinimalStyle.touchpadWidthRatioRange.upperBound,
            contentWidth - 220
        )
        let maxExtent = max(minExtent, availableMax)
        let canResize = availableMax > minExtent + 8
        let baseSavedWidth: Double
        if savedRatio <= 0 {
            let defaultWidth = PadMinimalStyle.defaultTouchpadWidthRatio * contentWidth
            baseSavedWidth = max(defaultWidth, contentWidth - maxDefaultDockWidth)
        } else {
            baseSavedWidth = PadMinimalStyle.clampedTouchpadRatio(savedRatio, split: true) * contentWidth
        }
        let committed = min(maxExtent, max(minExtent, baseSavedWidth))
        let current = min(maxExtent, max(minExtent, committed + dragOffset))
        return Self(
            minExtent: minExtent,
            maxExtent: maxExtent,
            committedExtent: committed,
            currentExtent: current,
            canResize: canResize
        )
    }

    public func committedRatio(afterDrag delta: Double, total: Double, split: Bool) -> Double {
        let clampedExtent = min(maxExtent, max(minExtent, committedExtent + delta))
        return PadMinimalStyle.clampedTouchpadRatio(clampedExtent / max(1, total), split: split)
    }
}

/// Persisted selection and order for the 0–4 auxiliary keys in iOS Minimal Mode.
public struct PadMinimalUtilities: Codable, Equatable, Sendable {
    public static let storageKey = "yunpad.minimalUtilities"
    public static let keyboardID = "minimal-keyboard"
    public static let maxCount = 4
    public static let defaults = ["undo-voice", "backspace", "escape", keyboardID]
    private static let excludedIDs: Set<String> = ["voice-f6", "return", "more"]

    public var order: [String]

    public init(order: [String] = Self.defaults) {
        self.order = Self.sanitized(order)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = try container.decode([String].self, forKey: .order)
        self.order = Self.sanitized(rawOrder)
    }

    public static func sanitized(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in ids where !id.isEmpty && !excludedIDs.contains(id) && seen.insert(id).inserted {
            result.append(id)
            if result.count == maxCount { break }
        }
        return result
    }

    public var isFull: Bool { order.count >= Self.maxCount }

    @discardableResult
    public mutating func toggle(_ id: String) -> Bool {
        if let index = order.firstIndex(of: id) {
            order.remove(at: index)
            return true
        }
        guard !id.isEmpty, !Self.excludedIDs.contains(id), !isFull else { return false }
        order.append(id)
        return true
    }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let validSource = source.filter { order.indices.contains($0) }
        guard !validSource.isEmpty else { return }
        let moving = validSource.map { order[$0] }
        let removedBeforeDestination = validSource.filter { $0 < destination }.count
        for index in validSource.reversed() {
            order.remove(at: index)
        }
        let insertion = max(0, min(order.count, destination - removedBeforeDestination))
        order.insert(contentsOf: moving, at: insertion)
        order = Self.sanitized(order)
    }

    public func visible(available: Set<String>) -> [String] {
        let allowed = available.union([Self.keyboardID])
        return order.filter { allowed.contains($0) }
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self()
        }
        return saved
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// Stores only visible slots. Commands and per-app availability are resolved at display time.
public struct PadMainPanel: Codable, Equatable, Sendable {
    public static let defaults = ["voice-f6", "return", "escape", "tab", "undo-voice", "backspace",
                                  "select-all", "copy", "find"]
    public var order: [String]

    public init(order: [String] = Self.defaults) {
        self.order = order
    }

    public mutating func toggle(_ id: String) {
        if order.contains(id) { order.removeAll { $0 == id } }
        else { order.append(id) }
    }

    /// Shift visible keys to the drop position without moving slots for other apps.
    public mutating func move(_ source: String, to target: String, available: Set<String>) {
        guard source != target else { return }
        let slots = order.indices.filter { available.contains(order[$0]) && order[$0] != "more" }
        var visible = slots.map { order[$0] }
        guard let from = visible.firstIndex(of: source), let to = visible.firstIndex(of: target) else { return }
        visible.insert(visible.remove(at: from), at: to)
        for (index, id) in zip(slots, visible) { order[index] = id }
    }

    public static func span(_ id: String) -> Int {
        id == "voice-f6" || id == "return" ? 2 : 1
    }

    /// Filtering a scoped shortcut must never remove it from the user's saved layout.
    public func rows(available: Set<String>, accessible: Bool, fitsFive: Bool = false) -> [[String]] {
        var remaining = available.subtracting(["more"])
        let visible = order.filter { remaining.remove($0) != nil }
        let capacity = accessible ? 2 : 4
        var rows = [[String]]()
        var row = [String]()
        var used = 0
        for id in visible + ["more"] {
            let width = Self.span(id)
            if used + width > capacity {
                rows.append(row)
                row = []
                used = 0
            }
            row.append(id)
            used += width
        }
        // Avoid giving More a row of its own when five compact keys fit comfortably.
        if row == ["more"], !accessible, let last = rows.last, last.count == 4 {
            if fitsFive {
                rows[rows.count - 1].append("more")
                return rows
            }
            row.insert(rows[rows.count - 1].removeLast(), at: 0)
        }
        rows.append(row)
        return rows
    }
}

/// Stores only placement preferences. Shortcut definitions remain shared.
public struct PadLayouts: Codable, Equatable, Sendable {
    public struct Layout: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        public var strip: PadActionLayout
        public var more: PadActionLayout
        // Older layouts omitted this field. Keep their strip and more preferences intact.
        fileprivate var savedTools: PadActionLayout?
        fileprivate var savedPanel: PadMainPanel?
        fileprivate var copiedPresetID: UUID?

        public var iconPreset: Preset? { Preset.matching(copiedPresetID ?? id) }

        /// Keep the grid in More order without duplicating pinned keys.
        public func gridIDs(available: [String]) -> [String] {
            let pinned = Set(panel.order)
            return more.resolved(available: available).visible.filter { !pinned.contains($0) }
        }

        public var panel: PadMainPanel {
            get { savedPanel ?? .init() }
            set { savedPanel = newValue }
        }

        public var tools: PadActionLayout {
            get { (savedTools ?? PadTouchpadTool.defaults).resolved(available: PadTouchpadTool.ids) }
            set { savedTools = newValue.resolved(available: PadTouchpadTool.ids) }
        }
    }

    public static let codexID = UUID(uuidString: "37F81DA6-7A5E-42B8-9D88-E798DA4791E6")!
    public static let codexStrip = PadActionLayout(order: [
        "new-chat", "recent-chat", PadStripItem.focusButton.id, "history-back", "history-forward", "search-chat",
        "attention-chat", "prev-chat", "next-chat", "archive-chat", "app-switch"
    ])

    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case codex = "Codex"
        case paseo = "Paseo"
        case antigravity = "Antigravity"

        public init?(kind: PadAppProfile.Kind) {
            switch kind {
            case .codex: self = .codex
            case .paseo: self = .paseo
            case .antigravity: self = .antigravity
            default: return nil
            }
        }

        public var id: UUID {
            switch self {
            case .codex: PadLayouts.codexID
            case .paseo: UUID(uuidString: "FA1659CE-8ED0-4838-A0B2-26641BFB6C4A")!
            case .antigravity: UUID(uuidString: "D4803D61-8B09-4D38-AA4E-34964D0DCA73")!
            }
        }

        public var strip: PadActionLayout {
            switch self {
            case .codex: PadLayouts.codexStrip
            case .paseo: PadActionLayout(order: [
                "smart-confirm", "paseo-prev", "paseo-next", "paseo-recent", "prev-tab", "next-tab", "app-switch"
            ])
            case .antigravity: PadActionLayout(order: [
                "new-chat", "prev-chat", "next-chat", "search-chat", "archive-chat", "app-switch"
            ])
            }
        }

        public static func matching(_ id: UUID) -> Self? {
            allCases.first { $0.id == id }
        }
    }

    private var returnLayout: UUID?

    public mutating func installLibrary() {
        for preset in Preset.allCases { install(preset) }
    }

    private mutating func install(_ preset: Preset) {
        if let index = items.firstIndex(where: { $0.id == preset.id }) {
            if preset == .paseo {
                let old = items[index].strip.order
                if old == ["prev-tab", "next-tab", "paseo-recent", "app-switch"] {
                    items[index].strip.order = preset.strip.order
                } else {
                    let added = preset.strip.order.prefix(3).filter { !old.contains($0) }
                    items[index].strip.order.insert(contentsOf: added, at: 0)
                }
                return
            }
            guard preset == .codex else { return }
            let order = items[index].strip.order
            if !order.contains(PadStripItem.focusButton.id), let position = order.firstIndex(of: "new-chat") {
                items[index].strip.order.insert(PadStripItem.focusButton.id, at: position + 1)
            }
            var previousDefault = Self.codexStrip.order
            previousDefault.swapAt(1, 2)
            if items[index].strip.order == previousDefault {
                items[index].strip.order = Self.codexStrip.order
            }
            return
        }
        var name = preset.rawValue
        var suffix = 2
        while items.contains(where: { $0.name == name }) {
            name = "\(preset.rawValue) \(suffix)"
            suffix += 1
        }
        items.append(Layout(id: preset.id, name: name, strip: preset.strip, more: current.more,
                            savedTools: current.savedTools, savedPanel: current.savedPanel))
    }

    public mutating func activate(_ preset: Preset?) {
        if let preset {
            install(preset)
            guard selected != preset.id else { return }
            // Keep the original manual choice through consecutive app switches.
            if returnLayout == nil { returnLayout = selected }
            selected = preset.id
        } else if let previous = returnLayout {
            select(previous)
        }
    }

    public var canDeleteCurrent: Bool {
        Preset.matching(selected) == nil && items.filter { Preset.matching($0.id) == nil }.count > 1
    }

    public private(set) var items: [Layout]
    public private(set) var selected: UUID

    public init(name: String, legacyMore: PadActionLayout = .init()) {
        let first = Layout(id: UUID(), name: name, strip: .init(), more: legacyMore)
        items = [first]
        selected = first.id
    }

    public var current: Layout {
        get { items.first { $0.id == selected } ?? items[0] }
        set {
            guard let index = items.firstIndex(where: { $0.id == newValue.id }) else { return }
            items[index] = newValue
        }
    }

    public mutating func select(_ id: UUID) {
        if items.contains(where: { $0.id == id }) {
            returnLayout = nil
            selected = id
        }
    }

    public mutating func duplicate(name: String) {
        let copy = Layout(id: UUID(), name: name, strip: current.strip, more: current.more, savedTools: current.savedTools,
                          savedPanel: current.savedPanel, copiedPresetID: current.iconPreset?.id)
        items.append(copy)
        select(copy.id)
    }

    public mutating func deleteCurrent() {
        guard canDeleteCurrent else { return }
        items.removeAll { $0.id == selected }
        select(items.first { Preset.matching($0.id) == nil }!.id)
    }

    private static func storageKey(_ hostID: UUID?) -> String {
        hostID.map { "yunpad.layouts." + $0.uuidString } ?? "yunpad.layouts"
    }

    public static func load(from defaults: UserDefaults = .standard, defaultName: String, hostID: UUID? = nil) -> Self {
        let decoder = JSONDecoder()
        var result: Self
        if let data = defaults.data(forKey: storageKey(hostID)) ?? defaults.data(forKey: "yunpad.layouts"),
           let saved = try? decoder.decode(Self.self, from: data), !saved.items.isEmpty {
            result = saved
        } else {
            let legacy = defaults.data(forKey: "yunpad.moreLayout").flatMap {
                try? decoder.decode(PadActionLayout.self, from: $0)
            }
            result = Self(name: defaultName, legacyMore: legacy ?? .init())
        }
        if defaults.bool(forKey: "yunpad.showAirMouse") {
            for index in result.items.indices where result.items[index].savedTools == nil {
                result.items[index].tools.hidden.remove(PadTouchpadTool.airMouse.rawValue)
            }
        }
        return result
    }

    public func save(to defaults: UserDefaults = .standard, hostID: UUID? = nil) {
        // Automatic selection lasts only while the current Mac app is active.
        var snapshot = self
        snapshot.activate(nil)
        if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: Self.storageKey(hostID)) }
    }
}

public struct PadStripItem: Identifiable, Sendable {
    public let id: String
    public static let focusButton = PadDeckButton(
        id: "focus-composer", title: "聚焦输入", subtitle: "当前会话",
        systemImage: "text.cursor", command: .focusCodexComposer
    )

    public enum Action: Sendable, Equatable {
        case shortcut(PadShortcut)
        case archiveThread
        case smartConfirm(target: String)
        case focusComposer
    }

    public let action: Action
    public var title: String {
        switch action {
        case .shortcut(let key): key.title
        case .archiveThread: "归档会话"
        case .smartConfirm: "智能确认"
        case .focusComposer: Self.focusButton.title
        }
    }
    public var legend: String {
        switch action {
        case .shortcut(let key): key.legend
        case .archiveThread: "当前会话"
        case .smartConfirm(let target): target == "sh.paseo.desktop" ? "下一步/提交" : "确定/允许"
        case .focusComposer: Self.focusButton.subtitle
        }
    }

    public func command(extendedKeys: Bool) -> PadCommand? {
        switch action {
        case .shortcut(let key): key.command(extendedKeys: extendedKeys)
        case .archiveThread: nil
        case .smartConfirm(let target): .smartAction(.confirm, target: target)
        case .focusComposer: Self.focusButton.command
        }
    }

    public let sensitive: Bool
    public let active: Bool

    public static func catalog(profile: PadAppProfile, shortcuts: [PadShortcut], bundle: String?) -> [Self] {
        let builtins = [PadAppProfile.appSwitch] + profile.stripShortcuts
        let active = Set(builtins.map(\.id))
        var seen = Set<String>()
        // Keep inactive slots editable without storing a foreground app's command.
        var all = builtins + PadAppProfile.standard.stripShortcuts
            + PadAppProfile.codex.stripShortcuts + PadAppProfile.antigravity.stripShortcuts
            + PadAppProfile.paseo.stripShortcuts
        if let index = all.firstIndex(where: { $0.id == "new-chat" }) {
            let newChat = all.remove(at: index)
            all.insert(newChat, at: 1)
        }
        var items = all.filter { seen.insert($0.id).inserted }.map {
            Self(id: $0.id, action: .shortcut($0.shortcut), sensitive: $0.sensitive, active: active.contains($0.id))
        }
        if profile.kind == .codex {
            items.removeAll { $0.id == "archive-chat" }
            items.insert(Self(id: "archive-chat", action: .archiveThread, sensitive: true, active: true),
                         at: items.firstIndex(where: { !$0.active }) ?? items.endIndex)
        }
        if let index = items.firstIndex(where: { $0.id == "new-chat" }) {
            items.insert(Self(id: focusButton.id, action: .focusComposer, sensitive: false,
                              active: profile.kind == .codex), at: index + 1)
        }
        if let bundle, !bundle.isEmpty {
            items.insert(Self(id: "smart-confirm", action: .smartConfirm(target: bundle),
                              sensitive: true, active: true), at: 0)
        }
        return items + shortcuts.filter(\.isValid).map {
            Self(id: "custom-\($0.id.uuidString)", action: .shortcut($0), sensitive: true,
                 active: $0.applies(toFrontmostBundleID: bundle))
        }
    }
}
