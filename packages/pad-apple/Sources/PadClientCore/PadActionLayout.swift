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
