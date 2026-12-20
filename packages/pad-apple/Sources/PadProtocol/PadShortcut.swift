import Foundation

/// A local, single chord. No sequences, scripts or held modifiers.
public struct PadShortcut: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var key: PadKeyCode
    public var modifiers: PadModifierFlags
    public var appBundleID: String?
    public var appName: String?
    // Optional local presentation identifiers keep older saved shortcuts decodable.
    public var iconID: String?
    public var colorID: String?

    public init(
        id: UUID = UUID(),
        title: String,
        key: PadKeyCode,
        modifiers: PadModifierFlags,
        appBundleID: String? = nil,
        appName: String? = nil,
        iconID: String? = nil,
        colorID: String? = nil
    ) {
        self.id = id
        self.iconID = iconID
        self.colorID = colorID
        self.title = title
        self.key = key
        self.modifiers = modifiers
        let trimmedBundleID = appBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appBundleID = (trimmedBundleID?.isEmpty == false) ? trimmedBundleID : nil
        let trimmedAppName = appName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = (self.appBundleID != nil && trimmedAppName?.isEmpty == false) ? trimmedAppName : nil
    }

    public var normalizedBundleID: String? {
        guard let trimmed = appBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }

    public var isGlobal: Bool {
        normalizedBundleID == nil
    }

    public var scopeLabel: String {
        if let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let bundleID = appBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty {
            return bundleID
        }
        return "全部应用"
    }

    public func applies(toFrontmostBundleID bundleIdentifier: String?) -> Bool {
        guard let expected = normalizedBundleID else { return true }
        guard let actual = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !actual.isEmpty else {
            return false
        }
        return actual == expected
    }

    public static let keys: [PadKeyCode] = [
        .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z,
        .zero, .one, .two, .three, .four, .five, .six, .seven, .eight, .nine,
        .tab, .returnKey, .space, .escape, .leftArrow, .rightArrow, .upArrow, .downArrow, .minus, .equal, .f5, .f6, .leftBracket, .rightBracket
    ]

    public static let legends = Dictionary(uniqueKeysWithValues: zip(keys,
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init) +
        ["Tab", "↩", "␣", "Esc", "←", "→", "↑", "↓", "−", "=", "F5", "F6", "[", "]"]))

    public var legend: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
            + (Self.legends[key] ?? "")
    }

    public var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Self.keys.contains(key)
            && !modifiers.isEmpty && modifiers.isSubset(of: [.command, .option, .control, .shift])
    }

    public func command(extendedKeys: Bool) -> PadCommand? {
        guard isValid else { return nil }
        if !extendedKeys {
            switch key {
            case .a, .z, .c, .v, .w, .e, .u, .equal, .minus, .tab, .returnKey, .space, .escape,
                 .leftArrow, .rightArrow, .upArrow, .downArrow, .f5, .f6: break
            default: return nil
            }
        }
        return .keyTap(keyCode: key, modifiers: modifiers, emitModifierFlagsChanged: true)
    }
}
