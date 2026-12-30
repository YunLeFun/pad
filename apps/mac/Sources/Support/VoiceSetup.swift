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

struct VoiceContextMenu: View {
    let server: PadLANServer
    @Binding var showGuide: Bool

    var body: some View {
        Button { showGuide = true } label: {
            Label("语音配置…", systemImage: "mic")
        }
        Button { server.voice.method.openSettings() } label: {
            Label(server.voice.method.settingsTitle, systemImage: "gearshape")
        }
        Divider()
        Section("听写工具") {
            Toggle("跟随系统", isOn: Binding(
                get: { server.followsSystemInput },
                set: { server.setFollowsSystemInput($0) }
            ))
            ForEach(MacVoiceInputMethod.allCases, id: \.self) { method in
                Button {
                    server.selectVoiceInputMethod(method)
                } label: {
                    Label {
                        Text(method.name + (!server.followsSystemInput && method == server.voice.method ? " ✓" : ""))
                    } icon: {
                        VoiceMethodIcon(method: method, size: 16)
                    }
                }
            }
        }.disabled(!server.canConfigureVoice)
    }
}

struct VoiceSetupGuidePopover: View {
    let server: PadLANServer
    let onTestTrigger: () -> Void
    let onDismiss: () -> Void
    @State private var editing = false

    private var voice: MacVoiceConfiguration { server.voice }

    private var status: String {
        guard let id = voice.method.bundleIdentifier else { return "Mac 收音" }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return "运行中" }
        return voice.method.applicationURL == nil ? "未检测到" : "未运行"
    }

    private var fixedMethodPicker: some View {
        HStack(spacing: 3) {
            ForEach(MacVoiceInputMethod.allCases, id: \.self) { method in
                let selected = method == voice.method
                Button {
                    server.selectVoiceInputMethod(method)
                    editing = method == .other && server.voice.shortcut == nil
                } label: {
                    HStack(spacing: 3) {
                        VoiceMethodIcon(method: method, size: 19)
                        Text(method.name).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(selected ? Color.accentColor.opacity(0.17) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("yunpad.voice.method.\(method.rawValue)")
            }
        }
        .padding(3)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("听写工具")
        .accessibilityIdentifier("yunpad.voice.method")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("语音配置", systemImage: "mic.fill").font(.headline)
                Spacer()
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 9) {
                Toggle("跟随系统", isOn: Binding(
                    get: { server.followsSystemInput },
                    set: { enabled in
                        editing = false
                        server.setFollowsSystemInput(enabled)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityIdentifier("yunpad.voice.followSystem")

                if server.followsSystemInput {
                    HStack(spacing: 6) {
                        VoiceMethodIcon(method: voice.method, size: 24)
                        Text(voice.method.name).fontWeight(.semibold)
                        Spacer()
                        Text(voice.automatic ? "自动读取" : "手动设置").foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("yunpad.voice.currentMethod")
                    Text("切换豆包或微信输入法时同步图标和快捷键。其他输入源沿用原先固定的工具。")
                        .foregroundStyle(.secondary)
                } else {
                    fixedMethodPicker
                }

                if !server.followsSystemInput && voice.method != .other {
                    Toggle("自动读取输入法快捷键", isOn: Binding(
                        get: { voice.automatic && !editing },
                        set: { enabled in
                            if enabled {
                                server.configureVoice(voice.method)
                                editing = false
                            } else {
                                editing = true
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack {
                    Text("触发键").font(.caption).foregroundStyle(.secondary)
                    Text(voice.localShortcut?.label ?? "未配置")
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("yunpad.voice.shortcut")
                    Spacer()
                    if voice.automatic && !editing {
                        Button { server.refreshVoiceShortcut() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("重新读取")
                        .accessibilityLabel("重新读取快捷键")
                    }
                    if !server.followsSystemInput {
                        Button(editing ? "取消" : "手动设置…") { editing.toggle() }
                    }
                }.controlSize(.small)

                if editing {
                    VoiceShortcutEditor(initial: voice.localShortcut) { shortcut in
                        server.configureVoice(voice.method, manual: shortcut)
                        editing = false
                    }
                    .id(voice.method)
                }
            }
            .disabled(!server.canConfigureVoice)

            if !server.canConfigureVoice {
                Text("请先结束本次听写或收音，再更改配置。").foregroundStyle(.secondary)
            } else if editing {
                Text("选择与听写工具一致的按键。保存后，手机和 Mac 都使用手动设置。").foregroundStyle(.secondary)
            } else if let issue = voice.issue {
                Text(server.followsSystemInput ? issue + "关闭「跟随系统」可手动配置。" : issue)
                    .foregroundStyle(.orange)
            } else if voice.localShortcut != voice.shortcut {
                Text("已保留旧设置，手机仍用 F6。重新选择后，手机和 Mac 将共用快捷键。")
            } else if voice.automatic && !server.followsSystemInput {
                Text("开始听写前会重新读取，手机和 Mac 共用此快捷键。").foregroundStyle(.secondary)
            }

            Text(voice.method.guide).foregroundStyle(.secondary)

            HStack {
                Button(voice.method.settingsTitle) {
                    onDismiss()
                    voice.method.openSettings()
                }
                Spacer()
                Button("测试触发") {
                    onDismiss()
                    onTestTrigger()
                }
                .buttonStyle(.borderedProminent)
                .disabled(voice.localShortcut == nil || editing)
            }.controlSize(.small)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(width: 332)
        .onAppear { server.refreshVoiceShortcut() }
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
