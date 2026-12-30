#if os(macOS)
import Foundation

/// A resolved setting. Only an explicit manual override is persisted, never an inferred chord.
public struct MacVoiceConfiguration: Equatable, Sendable {
    static let followKey = "yunpad.followSystemVoiceInput"
    static let storageKey = "yunpad.voiceConfiguration"

    public let method: MacVoiceInputMethod
    public let automatic: Bool
    public let shortcut: MacVoiceShortcut?
    public let issue: String?
    private let legacyLocalShortcut: MacVoiceShortcut?

    public var localShortcut: MacVoiceShortcut? { legacyLocalShortcut ?? shortcut }
    public var supportsPhoneMicrophone: Bool { method.bundleIdentifier != nil && shortcut != nil }

    init(method: MacVoiceInputMethod, manual: MacVoiceShortcut? = nil,
         legacyLocalShortcut: MacVoiceShortcut? = nil,
         read: (MacVoiceInputMethod) throws -> MacVoiceShortcut = VoiceShortcutReader.read) {
        self.method = method
        self.legacyLocalShortcut = legacyLocalShortcut
        automatic = manual == nil && method != .other
        if let manual {
            shortcut = manual
            issue = nil
        } else if method == .other {
            shortcut = nil
            issue = "请先录入听写工具的开关快捷键。"
        } else {
            do {
                shortcut = try read(method)
                issue = nil
            } catch {
                shortcut = nil
                switch error {
                case VoiceShortcutReader.Failure.disabled:
                    issue = "语音快捷键已关闭。请在\(method.name)启用后重新读取。"
                case VoiceShortcutReader.Failure.unsupported:
                    issue = "无法识别这个快捷键。请手动录入开关式快捷键。"
                default:
                    issue = "未读到\(method.name)的快捷键。请检查输入法设置或手动录入。"
                }
            }
        }
    }

    static func manualShortcut(for method: MacVoiceInputMethod, in defaults: UserDefaults) -> MacVoiceShortcut? {
        guard let saved = defaults.dictionary(forKey: storageKey)?[method.rawValue] as? [String: Any],
              let codes = saved["keyCodes"] as? [Int], let count = saved["tapCount"] as? Int else { return nil }
        return MacVoiceShortcut(keyCodes: codes, tapCount: count)
    }

    static func load(from defaults: UserDefaults, initialMethod: @autoclosure () -> MacVoiceInputMethod? = nil,
                     read: (MacVoiceInputMethod) throws -> MacVoiceShortcut = VoiceShortcutReader.read) -> Self {
        if let raw = defaults.dictionary(forKey: storageKey)?["method"] as? String,
           let method = MacVoiceInputMethod(rawValue: raw) {
            return Self(method: method, manual: manualShortcut(for: method, in: defaults), read: read)
        }
        let previous = defaults.string(forKey: "yunpad.macVoiceShortcut")
        if previous == nil, let method = initialMethod() {
            return Self(method: method, read: read)
        }
        // Existing local-only choices never changed the phone's F6 binding.
        let legacy: MacVoiceShortcut? = switch previous {
        case "fnSpace": MacVoiceShortcut(keyCodes: [63, 49])
        case "f5": MacVoiceShortcut(keyCodes: [96])
        case "fnTap": MacVoiceShortcut(keyCodes: [63])
        default: nil
        }
        return Self(method: .weType, manual: .f6, legacyLocalShortcut: legacy)
    }

    func save(to defaults: UserDefaults, pinMethod: Bool = true) {
        var values = defaults.dictionary(forKey: Self.storageKey) ?? [:]
        if pinMethod { values["method"] = method.rawValue }
        if !automatic, let shortcut {
            values[method.rawValue] = ["keyCodes": shortcut.keyCodes, "tapCount": shortcut.tapCount]
        } else {
            values.removeValue(forKey: method.rawValue)
        }
        defaults.set(values, forKey: Self.storageKey)
    }
}
#endif
