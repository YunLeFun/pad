import PadClientCore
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
                Text("快捷键可设为「全部应用」显示，或仅在指定 Mac 应用前台时显示在快捷条与「更多功能」。轻点修改，左滑删除。此处排序用于快捷栏默认排列。修改或删除快捷键会影响所有布局。请先在 Mac 上配置对应快捷键，例如 Skydive 的 ⌘D。")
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
        "指针模式下，在右侧浅色区域单指上下滑动，或双指落下后直接滑动。", "开启编程手势后，按住一指，再用另一指轻点右侧发送 Tab。",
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
            Text("拖动触控板边缘的短条可调整大小，双击短条可恢复默认大小。放大后可上下滚动按键区。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
    }
}

struct LayoutMenu: View {
    @Binding var layouts: PadLayouts
    let chips: [PadStripItem]
    @State private var editing = false
    @State private var naming = false
    @State private var copying = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        Menu {
            Picker("切换布局", selection: Binding(get: { layouts.selected }, set: { layouts.select($0) })) {
                ForEach(layouts.items) { Text($0.name).tag($0.id) }
            }.pickerStyle(.inline)
            Divider()
            Button("编辑快捷栏", systemImage: "slider.horizontal.3") { editing = true }
            Button("另存为新布局", systemImage: "plus.square.on.square") {
                copying = true
                name = ""
                naming = true
            }
            Button("重命名", systemImage: "pencil") {
                copying = false
                name = layouts.current.name
                naming = true
            }
            if layouts.items.count > 1 {
                Button("删除当前布局", systemImage: "trash", role: .destructive) { deleting = true }
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "rectangle.3.group")
                Text(layouts.current.name).font(.caption2).lineLimit(1)
            }
            .frame(width: 52, height: 44)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel("切换布局，当前为" + layouts.current.name)
        .accessibilityIdentifier("yunpad.layouts")
        .sheet(isPresented: $editing) {
            StripEditor(chips: chips, layout: $layouts.current)
        }
        .alert(copying ? "另存为新布局" : "重命名布局", isPresented: $naming) {
            TextField("布局名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if copying { layouts.duplicate(name: trimmed) } else { layouts.current.name = trimmed }
            }.disabled(trimmed.isEmpty || duplicate)
        } message: {
            Text(duplicate ? "该名称已使用，请换一个名称。" : "快捷栏和「更多功能」的排列会一起保存。")
        }
        .confirmationDialog("删除「\(layouts.current.name)」？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除布局", role: .destructive) { layouts.deleteCurrent() }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        layouts.items.contains { $0.name == trimmed && (copying || $0.id != layouts.selected) }
    }
}

private struct StripEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var layout: PadLayouts.Layout
    @State private var draft: PadActionLayout
    let chips: [PadStripItem]

    init(chips: [PadStripItem], layout: Binding<PadLayouts.Layout>) {
        self.chips = chips
        _layout = layout
        _draft = State(initialValue: layout.wrappedValue.strip.resolved(available: chips.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(draft.order, id: \.self) { id in
                        if let chip = chips.first(where: { $0.id == id }) {
                            let hidden = draft.hidden.contains(id)
                            HStack {
                                Button {
                                    if hidden { draft.hidden.remove(id) } else { draft.hidden.insert(id) }
                                } label: {
                                    Image(systemName: hidden ? "eye.slash" : "eye")
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel((hidden ? "显示" : "隐藏") + chip.key.title)
                                Text(chip.key.title).foregroundStyle(hidden ? .secondary : .primary)
                                Spacer()
                                Text(chip.active ? chip.key.legend : "其他应用")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { draft.order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("拖动手柄排序，点眼睛显示或隐藏。应用专属按钮仅在对应应用位于前台时显示。")
                }
                Button("恢复默认排列") { draft = .init(order: chips.map(\.id)) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("快捷栏 · " + layout.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { layout.strip = draft; dismiss() }
                }
            }
        }
    }
}
