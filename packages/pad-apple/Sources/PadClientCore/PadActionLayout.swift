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

/// Stores only placement preferences. Shortcut definitions remain shared.
public struct PadLayouts: Codable, Equatable, Sendable {
    public struct Layout: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        public var strip: PadActionLayout
        public var more: PadActionLayout
        // Older layouts omitted this field. Keep their strip and more preferences intact.
        fileprivate var savedTools: PadActionLayout?

        public var tools: PadActionLayout {
            get { (savedTools ?? PadTouchpadTool.defaults).resolved(available: PadTouchpadTool.ids) }
            set { savedTools = newValue.resolved(available: PadTouchpadTool.ids) }
        }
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
        if items.contains(where: { $0.id == id }) { selected = id }
    }

    public mutating func duplicate(name: String) {
        let copy = Layout(id: UUID(), name: name, strip: current.strip, more: current.more, savedTools: current.savedTools)
        items.append(copy)
        selected = copy.id
    }

    public mutating func deleteCurrent() {
        guard items.count > 1 else { return }
        items.removeAll { $0.id == selected }
        selected = items[0].id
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
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "yunpad.layouts") }
    }
}

public struct PadStripItem: Identifiable, Sendable {
    public let id: String
    public let key: PadShortcut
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
        let items = all.filter { seen.insert($0.id).inserted }.map {
            Self(id: $0.id, key: $0.shortcut, sensitive: $0.sensitive, active: active.contains($0.id))
        }
        return items + shortcuts.filter(\.isValid).map {
            Self(id: "custom-\($0.id.uuidString)", key: $0, sensitive: true,
                 active: $0.applies(toFrontmostBundleID: bundle))
        }
    }
}
