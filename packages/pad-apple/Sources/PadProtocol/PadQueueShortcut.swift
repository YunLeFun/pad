/// The desktop application's follow-up policy determines whether a submission queues.
public enum PadQueueShortcut: String, CaseIterable, Sendable {
    case enter = "↩"
    case commandEnter = "⌘↩"
    case shiftEnter = "⇧↩"
    case optionEnter = "⌥↩"
    case commandShiftEnter = "⌘⇧↩"
    case tab = "⇥"

    /// Plain Return is already available on tap. Pin a custom shortcut only once.
    public var longPressChoices: [Self] {
        let defaults: [Self] = [.shiftEnter, .commandEnter, .optionEnter, .commandShiftEnter]
        return self == .enter ? defaults : [self] + defaults.filter { $0 != self }
    }

    public var command: PadCommand {
        let modifiers: PadModifierFlags = switch self {
        case .enter, .tab: []
        case .commandEnter: .command
        case .shiftEnter: .shift
        case .optionEnter: .option
        case .commandShiftEnter: [.command, .shift]
        }
        return .keyTap(keyCode: self == .tab ? .tab : .returnKey, modifiers: modifiers,
                       emitModifierFlagsChanged: !modifiers.isEmpty)
    }
}

public extension PadQueueShortcut {
    var displayName: String {
        switch self {
        case .enter: "回车"
        case .shiftEnter: "Shift + 回车"
        case .commandEnter: "Command + 回车"
        case .optionEnter: "Option + 回车"
        case .commandShiftEnter: "Command + Shift + 回车"
        case .tab: "Tab"
        }
    }

    /// Always keep plain Return reachable when the primary action is customized.
    func alternatives(pinned: Self) -> [Self] {
        ([Self.enter] + pinned.longPressChoices).filter { $0 != self }
    }
}
