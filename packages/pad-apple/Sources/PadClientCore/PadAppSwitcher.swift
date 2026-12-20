import Foundation
import PadProtocol

public enum PadAppSort: String, Sendable {
    case recent, name
}

public struct PadAppPins: RawRepresentable, Sendable {
    private var ids: [String] = []

    public init() {}

    public init?(rawValue: String) {
        guard let decoded = try? JSONDecoder().decode([String].self, from: Data(rawValue.utf8)) else {
            return nil
        }
        ids = decoded
    }

    public var rawValue: String {
        let data = (try? JSONEncoder().encode(ids)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public func contains(_ app: PadRunningApp) -> Bool {
        ids.contains(app.bundleIdentifier.lowercased())
    }

    public mutating func toggle(_ app: PadRunningApp) {
        let id = app.bundleIdentifier.lowercased()
        if contains(app) {
            ids.removeAll { $0 == id }
        } else {
            ids.append(id)
        }
    }

    /// Replace only visible slots so filtered and closed apps keep their positions.
    public mutating func reorderVisiblePins(_ apps: [PadRunningApp]) {
        let reordered = apps.map { $0.bundleIdentifier.lowercased() }
        let visible = Set(reordered)
        let slots = ids.indices.filter { visible.contains(ids[$0]) }
        guard slots.count == reordered.count, visible.count == reordered.count else { return }
        for (index, id) in zip(slots, reordered) {
            ids[index] = id
        }
    }

    public func ordered(_ apps: [PadRunningApp], by sort: PadAppSort, query: String = "") -> [PadRunningApp] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = apps.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(search)
        }
        let ranks = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        // Stable sorting preserves the Mac's recent order for unranked apps.
        return matches.sorted { lhs, rhs in
            let left = ranks[lhs.bundleIdentifier.lowercased()] ?? Int.max
            let right = ranks[rhs.bundleIdentifier.lowercased()] ?? Int.max
            if left != right { return left < right }
            guard sort == .name else { return false }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order == .orderedSame { return lhs.bundleIdentifier < rhs.bundleIdentifier }
            return order == .orderedAscending
        }
    }
}
