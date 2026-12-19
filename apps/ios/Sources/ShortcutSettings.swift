import PadProtocol
import SwiftUI

struct ShortcutSettings: View {
    @Binding var shortcuts: [PadShortcut]
    var frontmostAppName: String? = nil
    var frontmostBundleID: String? = nil
    @State private var editing: PadShortcut?

    var body: some View {
        List {
            Section {
                ForEach(shortcuts) { shortcut in
                    Button { editing = shortcut } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shortcut.title)
                                Text(shortcut.isGlobal ? "全部应用" : "仅 \(shortcut.scopeLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(shortcut.legend)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { shortcuts.remove(atOffsets: $0) }
                .onMove { shortcuts.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    editing = PadShortcut(title: "", key: .d, modifiers: .command)
                } label: {
                    Label("添加快捷键", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("yunpad.shortcuts.add")
            } footer: {
                Text("快捷键可设为「全部应用」显示，或仅在指定 Mac 应用前台时显示在快捷条与「更多功能」。轻点修改，左滑删除。此处排序仅调整主面板。请先在 Mac 上配置对应快捷键，例如 Skydive 的 ⌘D。")
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("自定义快捷键")
        .sheet(item: $editing) { item in
            ShortcutEditor(
                draft: item,
                frontmostAppName: frontmostAppName,
                frontmostBundleID: frontmostBundleID
            ) { saved in
                if let index = shortcuts.firstIndex(where: { $0.id == saved.id }) {
                    shortcuts[index] = saved
                } else {
                    shortcuts.append(saved)
                }
            }
        }
    }
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PadShortcut
    @State private var isAppScoped: Bool
    let frontmostAppName: String?
    let frontmostBundleID: String?
    let save: (PadShortcut) -> Void

    init(
        draft: PadShortcut,
        frontmostAppName: String?,
        frontmostBundleID: String?,
        save: @escaping (PadShortcut) -> Void
    ) {
        _draft = State(initialValue: draft)
        _isAppScoped = State(initialValue: !draft.isGlobal)
        self.frontmostAppName = frontmostAppName
        self.frontmostBundleID = frontmostBundleID
        self.save = save
    }

    private var normalizedFrontmostBundleID: String? {
        guard let trimmed = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private var bundleIDTextBinding: Binding<String> {
        Binding(
            get: { draft.appBundleID ?? "" },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let previousNormalized = draft.normalizedBundleID
                draft.appBundleID = trimmed.isEmpty ? nil : newValue
                if draft.normalizedBundleID != previousNormalized {
                    draft.appName = nil
                }
            }
        )
    }

    private func modifier(_ title: String, _ flag: PadModifierFlags) -> some View {
        Toggle(title, isOn: Binding(
            get: { draft.modifiers.contains(flag) },
            set: { enabled in
                if enabled { draft.modifiers.insert(flag) }
                else { draft.modifiers.remove(flag) }
            }
        ))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("按钮名称", text: $draft.title)
                    Picker("主键", selection: $draft.key) {
                        ForEach(PadShortcut.keys, id: \.self) { key in
                            Text(PadShortcut.legends[key] ?? "").tag(key)
                        }
                    }
                    LabeledContent("预览", value: draft.legend)
                }
                Section {
                    modifier("⌘ Command", .command)
                    modifier("⇧ Shift", .shift)
                    modifier("⌥ Option", .option)
                    modifier("⌃ Control", .control)
                } header: {
                    Text("至少选择一个修饰键")
                } footer: {
                    Text("点击按钮将向 Mac 发送一次组合键，执行结果取决于当前应用和系统快捷键设置。")
                }
                Section {
                    Picker("范围", selection: $isAppScoped) {
                        Text("全部应用").tag(false)
                        Text("仅指定应用").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: isAppScoped) { _, scoped in
                        if !scoped {
                            draft.appBundleID = nil
                            draft.appName = nil
                        } else if draft.normalizedBundleID == nil,
                                  let currentID = normalizedFrontmostBundleID {
                            draft.appBundleID = currentID
                            draft.appName = frontmostAppName
                        }
                    }
                    if isAppScoped {
                        if let currentID = normalizedFrontmostBundleID,
                           currentID.lowercased() != draft.normalizedBundleID {
                            Button("使用当前前台应用（\(frontmostAppName ?? currentID)）") {
                                draft.appBundleID = currentID
                                draft.appName = frontmostAppName
                            }
                        }
                        if !draft.isGlobal {
                            LabeledContent("当前绑定", value: draft.scopeLabel)
                        }
                        TextField("应用 Bundle ID", text: bundleIDTextBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("生效范围")
                } footer: {
                    if isAppScoped {
                        Text("仅当 Mac 前台应用的 Bundle ID 与此处匹配时显示该按钮，切到其他应用会自动隐藏。")
                    }
                }
            }
            .navigationTitle("编辑快捷键")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let normalized = PadShortcut(
                            id: draft.id,
                            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                            key: draft.key,
                            modifiers: draft.modifiers,
                            appBundleID: isAppScoped ? draft.appBundleID : nil,
                            appName: isAppScoped ? draft.appName : nil
                        )
                        save(normalized)
                        dismiss()
                    }
                    .disabled(!draft.isValid || (isAppScoped && draft.normalizedBundleID == nil))
                }
            }
        }
    }
}

struct GestureGuide: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection = 0
    @State private var start = Date()
    private let titles = ["移动", "右键", "滚动", "补全", "回车"]
    private let instructions = [
        "单指滑动，移动指针。", "双指同时轻点一次，触发右键。",
        "双指落下后立即滑动，滚动页面。", "开启编程手势后，按住一指，再用另一指轻点右侧发送 Tab。",
        "开启编程手势后，三指按住约 0.36 秒再松开，发送回车。"
    ]

    var body: some View {
        VStack(spacing: 12) {
            Picker("手势", selection: $selection) {
                ForEach(titles.indices, id: \.self) { index in Text(titles[index]).tag(index) }
            }
            .pickerStyle(.segmented)
            .onChange(of: selection) { start = Date() }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                let time = reduceMotion ? 0.65 : context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 1.9)
                let progress = min(1, max(0, (time - 0.25) / 0.8))
                HStack(spacing: 12) {
                    ForEach(0..<[1, 2, 2, 2, 3][selection], id: \.self) { index in
                        let down = switch selection {
                        case 1: time > 0.5 && time < 0.78
                        case 3: index == 0 ? time < 1.2 : time > 0.55 && time < 0.8
                        case 4: time > 0.3 && time < 0.82
                        default: time < 1.12
                        }
                        Circle().fill(Color.accentColor.opacity(down ? 0.65 : 0.08))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                            .scaleEffect(down ? 0.85 : 1)
                    }
                }
                .offset(x: selection == 0 ? 110 * (progress - 0.5) : 0,
                        y: selection == 2 ? 54 * (0.5 - progress) : 0)
                .frame(maxWidth: .infinity, minHeight: 112)
                .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
            }
            .accessibilityHidden(true)
            Text(instructions[selection]).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
    }
}
