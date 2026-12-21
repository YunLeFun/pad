import AppKit
import PadProtocol
import SwiftUI

/// Configurable local shortcut sent by macOS YunPad voice buttons so it matches the user's WeType configuration.
enum MacVoiceTriggerShortcut: String, CaseIterable, Identifiable {
    static let storageKey = "yunpad.macVoiceShortcut"

    case f6
    case fnSpace
    case f5
    case fnTap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .f6: "F6（推荐 · 微信输入法）"
        case .fnSpace: "Fn + 空格（微信输入法默认）"
        case .f5: "F5（系统听写）"
        case .fnTap: "单按 Fn"
        }
    }

    var shortLabel: String {
        switch self {
        case .f6: "F6"
        case .fnSpace: "Fn+空格"
        case .f5: "F5"
        case .fnTap: "Fn"
        }
    }

    var command: PadCommand {
        switch self {
        case .f6:
            .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)
        case .fnSpace:
            .keyTap(keyCode: .space, modifiers: .secondaryFn, emitModifierFlagsChanged: true)
        case .f5:
            .keyTap(keyCode: .f5, modifiers: [], emitModifierFlagsChanged: false)
        case .fnTap:
            .modifierTap(keyCode: .secondaryFn)
        }
    }

    static func resolve(_ raw: String) -> Self {
        Self(rawValue: raw) ?? .f6
    }
}

/// Detection and quick-launch helpers for WeType (微信输入法) voice dictation setup.
@MainActor
enum WeTypeVoiceSupport {
    static let weTypeBundleID = "com.tencent.inputmethod.wetype"
    static let fnConflictHint = "微信和微信输入法都用 Fn 启动语音时可能冲突。建议在 Mac 微信设置中关闭 Fn 语音快捷键，微信输入法统一用 F6。"

    static var isWeTypeRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: weTypeBundleID).isEmpty
    }

    static var weTypeAppURL: URL? {
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/WeType.app"),
            URL(fileURLWithPath: "/Library/Input Methods/WeType.app"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var weTypeSettingsURL: URL? {
        var candidates: [URL] = []
        if let appURL = weTypeAppURL {
            candidates.append(appURL.appendingPathComponent("Contents/MacOS/WeTypeSettings.app"))
        }
        candidates.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Input Methods/WeType.app/Contents/MacOS/WeTypeSettings.app")
        )
        candidates.append(
            URL(fileURLWithPath: "/Library/Input Methods/WeType.app/Contents/MacOS/WeTypeSettings.app")
        )
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var hasInstalledWeType: Bool {
        weTypeAppURL != nil || weTypeSettingsURL != nil
    }

    static func openWeTypeSettings() {
        if let settingsURL = weTypeSettingsURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: settingsURL, configuration: configuration)
            return
        }
        if let keyboardURL = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(keyboardURL)
        }
    }
}

/// Guided setup popover for aligning YunPad's voice trigger with WeType (微信输入法).
struct VoiceSetupGuidePopover: View {
    let onTestTrigger: () -> Void
    let onDismiss: () -> Void

    @AppStorage(MacVoiceTriggerShortcut.storageKey) private var shortcutRaw = MacVoiceTriggerShortcut.f6.rawValue

    private var shortcutBinding: Binding<MacVoiceTriggerShortcut> {
        Binding(
            get: { MacVoiceTriggerShortcut.resolve(shortcutRaw) },
            set: { shortcutRaw = $0.rawValue }
        )
    }

    private var statusBadge: (text: String, color: Color) {
        if WeTypeVoiceSupport.isWeTypeRunning {
            return ("微信输入法运行中", .green)
        }
        if WeTypeVoiceSupport.hasInstalledWeType {
            return ("微信输入法已安装", .secondary)
        }
        return ("未检测到微信输入法", .orange)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("语音输入配置引导")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                let badge = statusBadge
                Text(badge.text)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badge.color.opacity(0.14), in: Capsule())
                    .lineLimit(1)
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("云板触发快捷键")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("云板触发快捷键", selection: shortcutBinding) {
                        ForEach(MacVoiceTriggerShortcut.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 186)
                }
                Text("微信输入法默认开关为 Fn + 空格；推荐改为单按 F6 并开启全局生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                stepRow(
                    number: "1",
                    text: "打开「微信输入法设置 → 语音输入」，将「切换语音输入」设为单按 F6，并开启「快捷键全局生效」（或直接将上方云板触发键切为 Fn + 空格）。"
                )
                stepRow(number: "2", text: WeTypeVoiceSupport.fnConflictHint)
                stepRow(number: "3", text: "点击目标输入框后按语音键，待听写浮窗出现再说话，说完再按一次结束。")
            }

            HStack(spacing: 8) {
                Button {
                    WeTypeVoiceSupport.openWeTypeSettings()
                    onDismiss()
                } label: {
                    Text(WeTypeVoiceSupport.hasInstalledWeType ? "打开微信输入法设置" : "打开键盘设置")
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                Spacer()

                Button("测试触发") {
                    onDismiss()
                    onTestTrigger()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func stepRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(number)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(YunPadTheme.brandCobalt)
                .frame(width: 16, height: 16)
                .background(YunPadTheme.brandCobalt.opacity(0.14), in: Circle())
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
