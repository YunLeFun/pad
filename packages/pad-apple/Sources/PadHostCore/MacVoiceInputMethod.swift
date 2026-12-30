#if os(macOS)
import AppKit

public enum MacVoiceInputMethod: String, CaseIterable, Sendable {
    case doubao, weType, other

    public var name: String {
        switch self {
        case .doubao: "豆包输入法"
        case .weType: "微信输入法"
        case .other: "其他听写工具"
        }
    }

    public var bundleIdentifier: String? {
        switch self {
        case .doubao: "com.bytedance.inputmethod.doubaoime"
        case .weType: "com.tencent.inputmethod.wetype"
        case .other: nil
        }
    }

    var settingsFile: String? {
        switch self {
        case .doubao: "DoubaoIme/.com.apple.xpc.activityd/com.apple.xpc.activity"
        case .weType: "WeType/mmkv/wetype.settings"
        case .other: nil
        }
    }

    var settingsBundleIdentifier: String? {
        switch self {
        case .doubao: "com.bytedance.inputmethod.doubaoime.settings"
        case .weType: "com.tencent.WeTypeSettings"
        case .other: nil
        }
    }

    @MainActor
    public var applicationURL: URL? {
        guard let bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    @MainActor
    public var settingsURL: URL? {
        guard let applicationURL else { return nil }
        let path: String
        switch self {
        case .doubao: path = "Contents/Applications/DoubaoImeSettings.app"
        case .weType: path = "Contents/MacOS/WeTypeSettings.app"
        case .other: return nil
        }
        let url = applicationURL.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // Use the installed app's original artwork. A missing app should remain discoverable after installation.
    @MainActor private static var icons: [Self: NSImage] = [:]

    @MainActor
    public var icon: NSImage? {
        if let cached = Self.icons[self] { return cached }
        guard let url = applicationURL else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons[self] = image
        return image
    }
}
#endif
