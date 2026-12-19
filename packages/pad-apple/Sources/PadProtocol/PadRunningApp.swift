import Foundation

/// A regular macOS application exposed to the iOS app switcher.
public struct PadRunningApp: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { bundleIdentifier }
    public let bundleIdentifier: String
    public let name: String
    public let isFrontmost: Bool
    public let isHidden: Bool
    public let iconPNG: Data?

    public init(
        bundleIdentifier: String,
        name: String,
        isFrontmost: Bool = false,
        isHidden: Bool = false,
        iconPNG: Data? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.isFrontmost = isFrontmost
        self.isHidden = isHidden
        self.iconPNG = iconPNG
    }
}
