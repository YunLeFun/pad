#if os(macOS)
import CoreGraphics
import Foundation
import IOKit.hidsystem
import PadProtocol

/// One local dictation chord. Side-specific keys and tap timing stay on the Mac.
public struct MacVoiceShortcut: Equatable, Sendable {
    private struct Modifier: Sendable {
        let code: Int
        let flag: UInt64
        let side: UInt64
        let label: String

        init(_ code: Int, _ flag: CGEventFlags, _ side: Int32, _ label: String) {
            self.code = code
            self.flag = flag.rawValue
            self.side = UInt64(side)
            self.label = label
        }
    }

    // The first entry in a family is used when a setting omits the side of a modifier.
    private static let families: [[Modifier]] = [
        [.init(63, .maskSecondaryFn, 0, "Fn")],
        [.init(59, .maskControl, NX_DEVICELCTLKEYMASK, "⌃"), .init(62, .maskControl, NX_DEVICERCTLKEYMASK, "右⌃")],
        [.init(58, .maskAlternate, NX_DEVICELALTKEYMASK, "⌥"), .init(61, .maskAlternate, NX_DEVICERALTKEYMASK, "右⌥")],
        [.init(56, .maskShift, NX_DEVICELSHIFTKEYMASK, "⇧"), .init(60, .maskShift, NX_DEVICERSHIFTKEYMASK, "右⇧")],
        [.init(55, .maskCommand, NX_DEVICELCMDKEYMASK, "⌘"), .init(54, .maskCommand, NX_DEVICERCMDKEYMASK, "右⌘")],
    ]
    private static let modifiers = families.flatMap { $0 }
    public static let modifierPairs: [(left: Int, right: Int, symbol: String)] = families.compactMap {
        $0.count == 2 ? ($0[0].code, $0[1].code, $0[0].label) : nil
    }

    private static let functionKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    public static let legends: [Int: String] = {
        var names = Dictionary(uniqueKeysWithValues: PadShortcut.legends.map { (Int($0.key.rawValue), $0.value) })
        for (index, code) in functionKeys.enumerated() { names[code] = "F\(index + 1)" }
        names.merge([39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 49: "空格", 50: "`", 51: "⌫"]) { _, new in new }
        return names
    }()

    public let keyCodes: [Int]
    public let tapCount: Int

    /// Accept only a single unambiguous chord. A bare printable key must never be typed into the target.
    public init?(keyCodes: [Int], modifierFlags: UInt64 = 0, tapCount: Int = 1) {
        guard (1...2).contains(tapCount), keyCodes.count <= 6, Set(keyCodes).count == keyCodes.count else { return nil }
        var flags = modifierFlags
        let keys = keyCodes.filter { code in !Self.modifiers.contains { $0.code == code } }
        guard keys.count <= 1 else { return nil }
        if let key = keys.first, Self.functionKeys.contains(key), !keyCodes.contains(63) {
            // Function-key events carry the secondary Fn bit even without a physical Fn press.
            flags &= ~CGEventFlags.maskSecondaryFn.rawValue
        }
        var codes: [Int] = []
        for family in Self.families {
            let specified = family.filter { keyCodes.contains($0.code) || flags & $0.side != 0 }
            guard specified.count <= 1 else { return nil }
            if let modifier = specified.first {
                codes.append(modifier.code)
            } else if let first = family.first, flags & first.flag != 0 {
                codes.append(first.code)
            }
            for modifier in family { flags &= ~(modifier.flag | modifier.side) }
        }
        guard flags == 0 else { return nil }
        if let key = keys.first {
            guard Self.legends[key] != nil, !codes.isEmpty || Self.functionKeys.contains(key) || key == 48 else { return nil }
            codes.append(key)
        }
        guard !codes.isEmpty else { return nil }
        self.keyCodes = codes
        self.tapCount = tapCount
    }

    public static let f6 = MacVoiceShortcut(keyCodes: [97])!
    public static let presets: [MacVoiceShortcut] = [
        .f6, MacVoiceShortcut(keyCodes: [61])!, MacVoiceShortcut(keyCodes: [63, 49])!,
        MacVoiceShortcut(keyCodes: [96])!, MacVoiceShortcut(keyCodes: [63])!,
    ]

    public var label: String {
        let keys = keyCodes.compactMap { code -> String? in
            guard let modifier = Self.modifiers.first(where: { $0.code == code }) else { return Self.legends[code] }
            if keyCodes.count == 1, Self.modifierPairs.contains(where: { $0.left == code }) {
                return "左" + modifier.label
            }
            return modifier.label
        }
        return (tapCount == 2 ? "双击 " : "") + keys.joined(separator: " + ")
    }

    var eventSpecs: [PadKeyboardEventSpec] {
        let held = Self.modifiers.filter { keyCodes.contains($0.code) }
        let key = keyCodes.last.flatMap { Self.legends[$0] == nil ? nil : $0 }
        var events: [PadKeyboardEventSpec] = []
        for tap in 0..<tapCount {
            let interval: useconds_t = tap + 1 < tapCount ? 80_000 : 0
            var flags: UInt64 = 0
            for modifier in held {
                flags |= modifier.flag | modifier.side
                events.append(.flagsChanged(keyCode: UInt16(modifier.code), flagsRawValue: flags,
                                            delayAfterUs: key == nil && modifier.code == held.last?.code ? 40_000 : 12_000))
            }
            if let key {
                let keyFlags = flags | (Self.functionKeys.contains(key) ? CGEventFlags.maskSecondaryFn.rawValue : 0)
                events.append(.keyDown(keyCode: UInt16(key), flagsRawValue: keyFlags, delayAfterUs: 25_000))
                events.append(.keyUp(keyCode: UInt16(key), flagsRawValue: keyFlags, delayAfterUs: held.isEmpty ? interval : 12_000))
            }
            for modifier in held.reversed() {
                flags &= ~(modifier.flag | modifier.side)
                events.append(.flagsChanged(keyCode: UInt16(modifier.code), flagsRawValue: flags,
                                            delayAfterUs: flags == 0 ? interval : 12_000))
            }
        }
        return events
    }
}
#endif
