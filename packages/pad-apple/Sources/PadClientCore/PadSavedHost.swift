import Foundation

/// A local shortcut to an authorized Bonjour service. This record grants no trust.
public struct PadSavedHost: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    let installationID: UUID?

    private static let key = "yunpad.savedHosts"

    static func load(from defaults: UserDefaults, lastName: String?) -> [Self] {
        var hosts = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Self].self, from: $0) } ?? []
        // Older versions stored only the last authorized service name.
        if let lastName, !hosts.contains(where: { $0.name == lastName }) {
            hosts.insert(Self(id: UUID(), name: lastName, installationID: nil), at: 0)
            save(hosts, to: defaults)
        }
        return hosts
    }

    static func save(_ hosts: [Self], to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(hosts) { defaults.set(data, forKey: key) }
    }

    static func authorized(_ name: String, installationID: UUID?, in hosts: [Self]) -> [Self] {
        // Keep local layout identity when upgrading a legacy Mac or renaming its service.
        let previous = installationID.flatMap { id in hosts.first { $0.installationID == id } }
            ?? hosts.first { $0.name == name && $0.installationID == nil }
        let host = Self(id: previous?.id ?? UUID(), name: name, installationID: installationID)
        return [host] + hosts.filter { $0.id != host.id && $0.name != name }
    }
}
