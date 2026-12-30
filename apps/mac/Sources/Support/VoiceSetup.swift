import AppKit
import PadHostCore
import SwiftUI

@MainActor
extension MacVoiceInputMethod {
    var settingsTitle: String {
        settingsURL == nil ? "打开键盘设置" : "打开\(name)设置"
    }

    func openSettings() {
        if let settingsURL {
            NSWorkspace.shared.openApplication(at: settingsURL, configuration: .init())
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    var guide: String {
        switch self {
        case .doubao:
            "在豆包输入法「语音输入」中设置「免按模式」。想在其他输入法下使用时，开启「全局唤起语音」。"
        case .weType:
            "在微信输入法「语音输入」中设置开关快捷键，开启「快捷键全局生效」。如有冲突，可改用 F6。"
        case .other:
            "选择听写工具中按一次开始、再按一次结束的快捷键。使用 Mac 收音，云板无法检测这类工具的听写状态。"
        }
    }
}

struct VoiceMethodIcon: View {
    let method: MacVoiceInputMethod
    let size: CGFloat

    var body: some View {
        Group {
            if let image = method.icon {
                Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
            } else {
                Image(systemName: "mic.fill").font(.system(size: size * 0.75, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A nil selection follows macOS. The resolved tool is displayed separately.
private struct VoiceMethodPicker: View {
    let server: PadLANServer

    var body: some View {
        Picker("听写工具", selection: Binding<MacVoiceInputMethod?>(
            get: { server.followsSystemInput ? nil : server.voice.method },
            set: { choice in
                if let choice { server.selectVoiceInputMethod(choice) }
                else { server.setFollowsSystemInput(true) }
            }
        )) {
            Label("跟随系统", systemImage: "globe").tag(MacVoiceInputMethod?.none)
            ForEach(MacVoiceInputMethod.allCases, id: \.self) { method in
                Label {
                    Text(method.name)
                } icon: {
                    VoiceMethodIcon(method: method, size: 16)
                }
                .tag(Optional(method))
            }
        }
        .disabled(!server.canConfigureVoice)
        .accessibilityIdentifier("yunpad.voice.method")
    }
}

struct VoiceContextMenu: View {
    let server: PadLANServer
    @Binding var showGuide: Bool

    var body: some View {
        Button { showGuide = true } label: {
            Label("语音配置…", systemImage: "slider.horizontal.3")
        }
        Button { server.voice.method.openSettings() } label: {
            Label(server.voice.method.settingsTitle, systemImage: "gearshape")
        }
        Divider()
        VoiceMethodPicker(server: server).pickerStyle(.inline)
    }
}

struct VoiceSetupGuidePopover: View {
    let server: PadLANServer
    let onTestTrigger: () -> Void
    let onDismiss: () -> Void
    @State private var editingMethod: MacVoiceInputMethod?

    private var voice: MacVoiceConfiguration { server.voice }

    private var status: String {
        guard let id = voice.method.bundleIdentifier else { return "Mac 收音" }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return "运行中" }
        return voice.method.applicationURL == nil ? "未检测到" : "未运行"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("语音配置").font(.headline)
                PadInfoTip(title: "语音输入说明") {
                    Text(voice.method.guide)
                    Divider()
                    Text("「跟随系统」会在豆包和微信输入法之间同步切换。其他输入源沿用原先固定的工具。听写结束后才会切换。")
                    Text("开始听写前会重新读取开关键。手动设置按工具分别保存，可从快捷键菜单恢复自动读取。")
                    Text("先点入目标输入框，再点「测试触发」。看到听写提示后说话，再按一次语音键结束。")
                }
                Spacer()
                VoiceMethodPicker(server: server)
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .fixedSize()
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    methodSummary
                    Spacer(minLength: 4)
                    shortcutMenu
                }
                VStack(alignment: .leading, spacing: 6) {
                    methodSummary
                    shortcutMenu
                }
            }

            if !server.canConfigureVoice {
                Text("请先结束听写或收音，再更改配置。").foregroundStyle(.secondary)
            } else if let method = editingMethod, method == voice.method {
                VoiceShortcutEditor(initial: voice.localShortcut) { shortcut in
                    server.updateVoiceShortcut(shortcut, for: method)
                    editingMethod = nil
                }
                .id(method)
            } else if let issue = voice.issue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            } else if voice.localShortcut != voice.shortcut {
                Text("手机仍用 F6。重新选择快捷键后两端同步。").foregroundStyle(.secondary)
            }

            Divider()

            PadGlassGroup {
                HStack(spacing: 10) {
                    Button("打开设置") {
                        onDismiss()
                        voice.method.openSettings()
                    }
                    .help(voice.method.settingsTitle)
                    .accessibilityLabel(voice.method.settingsTitle)
                    .padActionStyle()
                    Spacer()
                    Button("测试触发") {
                        onDismiss()
                        onTestTrigger()
                    }
                    .padActionStyle(prominent: true)
                    .disabled(voice.localShortcut == nil || editingMethod != nil || !server.canConfigureVoice)
                }
                .controlSize(.regular)
                .buttonBorderShape(.capsule)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(width: 332)
        .onAppear { server.refreshVoiceShortcut() }
        .onChange(of: voice.method) { _, _ in editingMethod = nil }
        .onChange(of: server.followsSystemInput) { _, _ in editingMethod = nil }
    }

    private var methodSummary: some View {
        HStack(spacing: 8) {
            VoiceMethodIcon(method: voice.method, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.method.name).fontWeight(.medium)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var shortcutMenu: some View {
        if editingMethod != nil {
            Button("取消") { editingMethod = nil }.controlSize(.small)
        } else {
            Menu {
                if voice.method != .other {
                    Button {
                        server.updateVoiceShortcut(nil, for: voice.method)
                    } label: {
                        Label(voice.automatic ? "重新读取快捷键" : "恢复自动读取", systemImage: "arrow.clockwise")
                    }
                }
                Button { editingMethod = voice.method } label: {
                    Label("手动设置…", systemImage: "keyboard")
                }
            } label: {
                let mode = voice.automatic ? "自动读取" : "手动设置"
                let keys = voice.localShortcut?.label.replacingOccurrences(of: " + ", with: "+")
                Text(mode + " · " + (keys ?? "待配置"))
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!server.canConfigureVoice)
            .accessibilityLabel("语音快捷键，" + (voice.localShortcut?.label ?? "待配置"))
            .accessibilityIdentifier("yunpad.voice.shortcut")
            .help("自动读取或手动设置语音快捷键")
        }
    }
}

/// Choose keys without firing a global dictation hotkey while editing it.
private struct VoiceShortcutEditor: View {
    @State private var codes: Set<Int>
    @State private var key: Int
    @State private var doubleTap: Bool
    let onSave: (MacVoiceShortcut) -> Void

    private static let mainKeys = MacVoiceShortcut.legends.sorted {
        $0.value.localizedStandardCompare($1.value) == .orderedAscending
    }

    init(initial: MacVoiceShortcut?, onSave: @escaping (MacVoiceShortcut) -> Void) {
        let keys = initial?.keyCodes ?? []
        _key = State(initialValue: keys.first { MacVoiceShortcut.legends[$0] != nil } ?? -1)
        _codes = State(initialValue: Set(keys.filter { MacVoiceShortcut.legends[$0] == nil }))
        _doubleTap = State(initialValue: initial?.tapCount == 2)
        self.onSave = onSave
    }

    private var shortcut: MacVoiceShortcut? {
        MacVoiceShortcut(keyCodes: Array(codes) + (key == -1 ? [] : [key]), tapCount: doubleTap ? 2 : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Toggle("Fn", isOn: Binding(
                    get: { codes.contains(63) },
                    set: { if $0 { codes.insert(63) } else { codes.remove(63) } }
                )).toggleStyle(.button)
                ForEach(MacVoiceShortcut.modifierPairs, id: \.0) { left, right, symbol in
                    Picker(symbol, selection: Binding(
                        get: { codes.contains(right) ? right : (codes.contains(left) ? left : -1) },
                        set: { value in
                            codes.remove(left)
                            codes.remove(right)
                            if value >= 0 { codes.insert(value) }
                        }
                    )) {
                        Text(symbol).tag(-1)
                        Text("左" + symbol).tag(left)
                        Text("右" + symbol).tag(right)
                    }
                    .labelsHidden()
                    .tint(codes.contains(left) || codes.contains(right) ? .accentColor : nil)
                }
            }
            HStack {
                Picker("主键", selection: $key) {
                    Text("仅修饰键").tag(-1)
                    ForEach(Self.mainKeys, id: \.key) { code, label in
                        Text(label).tag(code)
                    }
                }
                Toggle("双击", isOn: $doubleTap)
            }
            HStack {
                Text(shortcut?.label ?? "请选择修饰键或功能键").foregroundStyle(.secondary)
                Spacer()
                Menu("常用") {
                    ForEach(MacVoiceShortcut.presets, id: \.keyCodes) { preset in
                        Button(preset.label) {
                            codes = Set(preset.keyCodes.filter { MacVoiceShortcut.legends[$0] == nil })
                            key = preset.keyCodes.first { MacVoiceShortcut.legends[$0] != nil } ?? -1
                            doubleTap = false
                        }
                    }
                }.fixedSize()
                Button("保存") { if let shortcut { onSave(shortcut) } }
                    .disabled(shortcut == nil)
            }
        }
        .controlSize(.small)
        .padding(9)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
    }
}
