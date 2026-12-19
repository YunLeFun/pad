import Foundation
import PadProtocol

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

public enum PadTouchpadTool: String, CaseIterable, Sendable {
    case liveView, capture, airMouse

    public static let ids = allCases.map(\.rawValue)
    public static let defaults = PadActionLayout(order: ids, hidden: [capture.rawValue, airMouse.rawValue])
}

/// Stores only visible slots. Commands and per-app availability are resolved at display time.
public struct PadMainPanel: Codable, Equatable, Sendable {
    public static let defaults = ["voice-f6", "return", "escape", "tab", "shift-tab", "backspace",
                                  "undo-voice", "copy", "select-all"]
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
        "attention-chat", "prev-chat", "next-chat", "app-switch"
    ])

    private var returnLayout: UUID?

    public mutating func installCodexLayout() {
        if let index = items.firstIndex(where: { $0.id == Self.codexID }) {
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
        var name = "Codex"
        var suffix = 2
        while items.contains(where: { $0.name == name }) {
            name = "Codex \(suffix)"
            suffix += 1
        }
        items.append(Layout(id: Self.codexID, name: name, strip: Self.codexStrip, more: current.more,
                            savedTools: current.savedTools, savedPanel: current.savedPanel))
    }

    public mutating func setCodexActive(_ active: Bool) {
        if active {
            installCodexLayout()
            guard selected != Self.codexID else { return }
            returnLayout = selected
            selected = Self.codexID
        } else if let previous = returnLayout {
            select(previous)
        }
    }

    public var canDeleteCurrent: Bool {
        selected != Self.codexID && items.filter { $0.id != Self.codexID }.count > 1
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
                          savedPanel: current.savedPanel)
        items.append(copy)
        select(copy.id)
    }

    public mutating func deleteCurrent() {
        guard canDeleteCurrent else { return }
        items.removeAll { $0.id == selected }
        select(items.first { $0.id != Self.codexID }!.id)
    }

    public static func load(from defaults: UserDefaults = .standard, defaultName: String) -> Self {
        let decoder = JSONDecoder()
        var result: Self
        if let data = defaults.data(forKey: "yunpad.layouts"),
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

    public func save(to defaults: UserDefaults = .standard) {
        // Automatic selection lasts only while the current Mac app is active.
        var snapshot = self
        snapshot.setCodexActive(false)
        if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: "yunpad.layouts") }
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
        case focusComposer
    }

    public let action: Action
    public var title: String {
        switch action {
        case .shortcut(let key): key.title
        case .focusComposer: Self.focusButton.title
        }
    }
    public var legend: String {
        switch action {
        case .shortcut(let key): key.legend
        case .focusComposer: Self.focusButton.subtitle
        }
    }

    public func command(extendedKeys: Bool) -> PadCommand? {
        switch action {
        case .shortcut(let key): key.command(extendedKeys: extendedKeys)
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
        if let index = all.firstIndex(where: { $0.id == "new-chat" }) {
            let newChat = all.remove(at: index)
            all.insert(newChat, at: 1)
        }
        var items = all.filter { seen.insert($0.id).inserted }.map {
            Self(id: $0.id, action: .shortcut($0.shortcut), sensitive: $0.sensitive, active: active.contains($0.id))
        }
        if let index = items.firstIndex(where: { $0.id == "new-chat" }) {
            items.insert(Self(id: focusButton.id, action: .focusComposer, sensitive: false,
                              active: profile.kind == .codex), at: index + 1)
        }
        return items + shortcuts.filter(\.isValid).map {
            Self(id: "custom-\($0.id.uuidString)", action: .shortcut($0), sensitive: true,
                 active: $0.applies(toFrontmostBundleID: bundle))
        }
    }
}
