import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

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
                        HStack(spacing: 12) {
                            Image(systemName: shortcut.displayIcon).actionIcon(shortcut.displayColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shortcut.title)
                                Text(shortcut.isGlobal ? "全部应用" : "仅 \(shortcut.scopeLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(shortcut.legend)
                                .font(.subheadline.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { shortcuts.remove(atOffsets: $0) }
                .onMove { shortcuts.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    editing = PadShortcut(title: "", key: .d, modifiers: .command)
                } label: {
                    Label("添加快捷键", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("yunpad.shortcuts.add")
                Menu {
                    ForEach(PadAppProfile.codexChatPresets, id: \.key) { preset in
                        Button("\(preset.title)  ·  \(preset.legend)") { editing = preset }
                    }
                } label: {
                    Label("添加 Codex 会话快捷键", systemImage: "number.square")
                }
                .accessibilityIdentifier("yunpad.shortcuts.codex")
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
                    NavigationLink {
                        ShortcutAppearancePicker(draft: $draft)
                    } label: {
                        HStack {
                            Image(systemName: draft.displayIcon).actionIcon(draft.displayColor)
                            Text("图标与颜色")
                            Spacer()
                            Text(draft.legend).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("yunpad.shortcuts.appearance")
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
                            appName: isAppScoped ? draft.appName : nil,
                            iconID: draft.iconID,
                            colorID: draft.colorID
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
        "指针模式下，从左侧或右侧箭头处单指上下滑动，或双指落下后直接滑动。", "开启编程手势后，按住一指，再用另一指轻点右侧发送 Tab。",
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

private struct LayoutIcons {
    private var images: [PadLayouts.Preset: UIImage] = [:]

    init() {
        for preset in PadLayouts.Preset.allCases {
            if let data = UserDefaults.standard.data(forKey: key(preset)) {
                images[preset] = UIImage(data: data)
            }
        }
    }

    private func key(_ preset: PadLayouts.Preset) -> String { "yunpad.layoutIcon." + preset.rawValue }

    mutating func remember(_ data: Data?, for preset: PadLayouts.Preset?) {
        guard let preset, let data, data.count <= 16_384,
              UserDefaults.standard.data(forKey: key(preset)) != data,
              let image = UIImage(data: data) else { return }
        images[preset] = image
        UserDefaults.standard.set(data, forKey: key(preset))
    }

    func image(_ layout: PadLayouts.Layout) -> Image {
        guard let preset = layout.iconPreset else { return Image(systemName: "rectangle.3.group") }
        if let logo = images[preset] { return Image(uiImage: logo).renderingMode(.original) }
        switch preset {
        case .codex: return Image(systemName: "c.square")
        case .paseo: return Image(systemName: "p.square")
        case .antigravity: return Image(systemName: "a.square")
        }
    }
}

struct LayoutMenu: View {
    @Binding var layouts: PadLayouts
    let client: PadLANClient
    @State private var icons = LayoutIcons()
    let automaticLayout: (PadLayouts.Preset) -> Binding<Bool>
    @State private var showingLibrary = false
    @Binding var editing: Bool
    let editPanel: () -> Void
    let enterMinimalMode: () -> Void
    let chips: [PadStripItem]
    @State private var naming = false
    @State private var copying = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        Menu {
            Button("极简模式", systemImage: "arrow.down.right.and.arrow.up.left", action: enterMinimalMode)
                .accessibilityIdentifier("yunpad.minimal.enter")
            Divider()
            Picker("切换布局", selection: Binding(get: { layouts.selected }, set: { layouts.select($0) })) {
                ForEach(layouts.items) { layout in
                    Label { Text(layout.name) } icon: { icons.image(layout) }.tag(layout.id)
                }
            }.pickerStyle(.inline)
            Button("布局库", systemImage: "square.grid.2x2") { showingLibrary = true }
                .accessibilityIdentifier("yunpad.layouts.library")
            Divider()
            Button("编辑主面板", systemImage: "square.grid.2x2", action: editPanel)
                .accessibilityIdentifier("yunpad.editPanel")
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
            if layouts.canDeleteCurrent {
                Button("删除当前布局", systemImage: "trash", role: .destructive) { deleting = true }
            }
        } label: {
            icons.image(layouts.current).resizable().scaledToFit()
                .frame(width: 26, height: 26)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("切换布局，当前为" + layouts.current.name)
        .accessibilityIdentifier("yunpad.layouts")
        .onChange(of: client.isConnected && client.supportsAppSwitcher, initial: true) { _, available in
            if available && !client.isLoadingRunningApps { client.requestRunningApps() }
        }
        .onChange(of: client.runningApps, initial: true) { _, apps in
            for app in apps {
                let profile = PadAppProfile.resolve(frontmostAppName: app.name, bundleIdentifier: app.bundleIdentifier)
                icons.remember(app.iconPNG, for: .init(kind: profile.kind))
            }
        }
        .onChange(of: client.hostAppIcon, initial: true) { _, data in
            let profile = PadAppProfile.resolve(frontmostAppName: client.hostFrontmostApp,
                                                bundleIdentifier: client.hostFrontmostBundleID)
            icons.remember(data, for: .init(kind: profile.kind))
        }
        .sheet(isPresented: $showingLibrary) {
            LayoutLibrary(layouts: $layouts, icons: icons, automaticLayout: automaticLayout)
        }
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
            Text(duplicate ? "该名称已使用，请换一个名称。" : "主面板、快捷栏、触控板工具和「更多功能」会一起保存。")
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

private struct LayoutLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var layouts: PadLayouts
    let icons: LayoutIcons
    let automaticLayout: (PadLayouts.Preset) -> Binding<Bool>

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Mac 切到已开启的应用时，云板会自动切换布局。离开后恢复手选布局。每套布局的面板、快捷栏和工具可单独编辑。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(PadLayouts.Preset.allCases) { preset in
                    if let layout = layouts.items.first(where: { $0.id == preset.id }) {
                        Section {
                            Button {
                                layouts.select(preset.id)
                                dismiss()
                            } label: {
                                HStack {
                                    icons.image(layout).resizable().scaledToFit()
                                        .frame(width: 38, height: 38).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(layout.name).font(.headline).foregroundStyle(.primary)
                                        Text(summary(preset)).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if layouts.selected == preset.id {
                                        Image(systemName: "checkmark").accessibilityLabel("当前布局")
                                    } else {
                                        Text("使用")
                                    }
                                }
                            }
                            .accessibilityIdentifier("yunpad.layouts.use" + preset.rawValue)
                            Toggle("自动切换", isOn: automaticLayout(preset))
                                .accessibilityLabel("自动切换 " + preset.rawValue + " 布局")
                                .accessibilityIdentifier("yunpad.layouts.auto" + preset.rawValue)
                        } header: {
                            Text(preset.rawValue).textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("布局库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func summary(_ preset: PadLayouts.Preset) -> String {
        switch preset {
        case .codex: "新建会话、项目会话导航、聚焦输入"
        case .paseo: "按左侧顺序切换会话、切换窗格内标签"
        case .antigravity: "新建、切换、搜索和归档会话"
        }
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
                                .accessibilityLabel((hidden ? "显示" : "隐藏") + chip.title)
                                Text(chip.id == "recent-chat" ? "项目会话导航" : chip.title).foregroundStyle(hidden ? .secondary : .primary)
                                Spacer()
                                Text(chip.id == "recent-chat" ? "Codex" : (chip.active ? chip.legend : "其他应用"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { draft.order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("拖动手柄排序，点眼睛显示或隐藏。应用专属按钮仅在对应应用位于前台时显示。")
                }
                Button("恢复默认排列") {
                    let base = PadLayouts.Preset.matching(layout.id)?.strip ?? PadActionLayout()
                    draft = base.resolved(available: chips.map(\.id))
                }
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

struct CodexShortcutFallback: View {
    let client: PadLANClient
    let session: UUID
    let openLiveView: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var recent = true
    @State private var feedback: String?
    @State private var failed = false
    @State private var count = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Button(action: openLiveView) {
                        Label("随身看屏，点选会话标题", systemImage: "play.display")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .padButtonStyle(prominent: true)
                    .disabled(!client.supportsLiveView)
                    HStack {
                        ForEach(PadAppProfile.codex.stripShortcuts.filter { $0.id.hasPrefix("history-") }) { item in
                            key(item.shortcut)
                        }
                    }
                    Picker("跳转方式", selection: $recent) {
                        Text("最近 1–6").tag(true)
                        Text("按位置 1–9").tag(false)
                    }.pickerStyle(.segmented)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
                        ForEach(recent ? PadAppProfile.codexRecentPresets : PadAppProfile.codexChatPresets,
                                id: \.key) { choice in key(choice) }
                    }
                    Text(feedback ?? "编号由 Codex 决定。若没有跳转，可打开随身看屏，在侧边栏点选会话。")
                        .font(.footnote)
                        .foregroundStyle(failed ? Color.orange : Color.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("yunpad.chat.feedback")
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .navigationTitle("切换会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }

    private func key(_ choice: PadShortcut) -> some View {
        Button {
            count += 1
            failed = true
            guard let command = choice.command(extendedKeys: client.supportsExtendedKeys),
                  client.supportsKeyCode(in: command) else {
                feedback = "请更新 Mac 端云板后再使用此快捷键。"
                return
            }
            guard client.sendCodexNavigation(choice, sessionID: session) else {
                feedback = "未发送，请检查连接并将 Codex 切到前台。"
                return
            }
            failed = false
            feedback = "第 \(count) 次操作 · 已提交 \(choice.legend)。若未跳转，请用随身看屏点选。"
            HapticEngine.shared.play(.keyTap)
        } label: {
            HStack(spacing: 5) {
                Text(choice.title).font(.subheadline.weight(.medium))
                Text(choice.legend).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .shortcutSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
    }
}

extension View {
    func archiveConfirmation(_ candidate: Binding<PadCodexThread?>,
                             archive: @escaping (PadCodexThread) -> Void) -> some View {
        alert("归档会话？", isPresented: Binding(
            get: { candidate.wrappedValue != nil },
            set: { if !$0 { candidate.wrappedValue = nil } }
        ), presenting: candidate.wrappedValue) { thread in
            Button("归档", role: .destructive) { archive(thread) }
            Button("取消", role: .cancel) {}
        } message: { thread in
            Text("「\(thread.project)」中的「\(thread.title)」")
        }
    }
}

struct CodexChatSwitcher: View {
    @State private var archiveCandidate: PadCodexThread?
    let client: PadLANClient
    let session: UUID
    let archive: (PadCodexThread) -> Void
    let openLiveView: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var byProject = false
    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    @State private var expanded: Set<UUID> = []
    @State private var collapsed: Set<UUID> = []
    private var browser: PadCodexBrowser { client.codexBrowser }
    private var busy: Bool { browser.loading || browser.opening != nil }

    var body: some View {
        if client.supportsCodexThreads {
            NavigationStack {
                threadList
                    .navigationTitle("切换会话")
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                                prompt: "搜索已加载的项目或会话")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("刷新会话列表", systemImage: "arrow.clockwise") {
                                client.requestCodexThreads(session: session)
                            }.disabled(busy || browser.loadingProject)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }
                        }
                    }
            }
            .archiveConfirmation($archiveCandidate) { thread in
                if session == client.activeSessionID { archive(thread) }
            }
            .onAppear {
                if browser.threads.isEmpty { client.requestCodexThreads(session: session) }
            }
            .onChange(of: browser.position?.id, initial: true) { _, _ in
                if let project = browser.position?.projectID { collapsed.remove(project) }
            }
            .onChange(of: browser.lastOpenRequest) { _, id in
                if id != nil { HapticEngine.shared.play(.click); dismiss() }
            }
        } else {
            CodexShortcutFallback(client: client, session: session, openLiveView: openLiveView)
        }
    }

    private var threadList: some View {
        let groups = PadCodexProject.groups(browser.displayedThreads, matching: searchText,
                                            currentID: browser.position?.id)
        return List {
            Picker("浏览方式", selection: $byProject) {
                Text("最近更新").tag(false)
                Text("按项目").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            if let message = browser.error {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if byProject {
                ForEach(groups) { group in
                    projectSection(group)
                }
            } else {
                let matches = groups.flatMap(\.threads)
                if let current = browser.current, matches.contains(where: { $0.id == current.id }) {
                    Section("当前会话") { row(current) }
                }
                let others = matches.filter { $0.id != browser.current?.id }
                    .sorted { $0.updatedAt > $1.updatedAt }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { thread in row(thread) }
                    } header: {
                        if !searchText.isEmpty { Text("搜索结果") }
                    }
                }
            }
            if groups.isEmpty && !browser.loading && browser.error == nil {
                ContentUnavailableView(searchText.isEmpty ? "没有本地会话" : "未找到匹配的会话",
                                       systemImage: "bubble.left.and.bubble.right")
            }
            if browser.loading {
                ProgressView("正在读取 Mac 上的会话").frame(maxWidth: .infinity)
            } else if browser.hasMore {
                Button(searchText.isEmpty ? "加载更早的会话" : "加载更多并继续搜索") {
                    client.requestCodexThreads(session: session, more: true)
                }.disabled(busy)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
    }

    private func projectSection(_ group: PadCodexProject) -> some View {
        let current = browser.position?.projectID == group.id
        let isOpen = !searchText.isEmpty || (!collapsed.contains(group.id)
            && (browser.position == nil || current || expanded.contains(group.id)))
        return Section {
            Button {
                if isOpen {
                    expanded.remove(group.id)
                    collapsed.insert(group.id)
                } else {
                    collapsed.remove(group.id)
                    expanded.insert(group.id)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(group.name).font(.headline).lineLimit(2)
                    Spacer()
                    Text(group.threads.count, format: .number)
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    if searchText.isEmpty {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.caption.bold()).foregroundStyle(.tertiary)
                    }
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!searchText.isEmpty)
            .accessibilityValue(isOpen ? "已展开" : "已折叠")
            if isOpen {
                ForEach(group.threads) { thread in row(thread) }
            }
        }
    }

    private func row(_ thread: PadCodexThread) -> some View {
        let selected = browser.current?.id == thread.id
        let label = HStack {
            VStack(alignment: .leading, spacing: 5) {
                Text(thread.title).fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 6) {
                    if !selected && thread.id == browser.position?.id {
                        Text("上次打开").foregroundStyle(.tint)
                    }
                    if !byProject { Text(thread.project).lineLimit(1) }
                    Text(thread.updatedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .lineLimit(1).layoutPriority(1)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if browser.opening == thread.id { ProgressView() }
            else if selected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint).accessibilityLabel("当前会话")
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, byProject ? 30 : 0)
        .contentShape(Rectangle())
        return Group {
            if selected {
                label.accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isSelected)
            } else {
                Button {
                    client.openCodexThread(thread, session: session)
                } label: { label }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if client.supportsCodexArchive {
                Button("归档", systemImage: "archivebox") { archiveCandidate = thread }
                    .tint(.orange)
                    .disabled(busy)
            }
        }
    }
}

struct CodexNavigationStrip: View {
    let browser: PadCodexBrowser
    let open: () -> Void
    let navigate: (PadCodexThread) -> Void

    var body: some View {
        let anchor = browser.position
        let rows = browser.projectThreads
        HStack(spacing: 5) {
            Button(action: open) {
                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Text(anchor?.title ?? "切换会话").font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                    HStack(spacing: 4) {
                        Text(anchor?.project ?? "最近更新")
                        if browser.loadingProject {
                            ProgressView().controlSize(.mini)
                        } else if let index = rows.firstIndex(where: { $0.id == anchor?.id }) {
                            Text("\(index + 1)/\(rows.count)").monospacedDigit().fixedSize()
                        }
                    }.font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(width: 116, height: 44)
                .shortcutSurface()
            }
            .accessibilityIdentifier("yunpad.chat.switch")
            HStack(spacing: 0) {
                destination("上一个", "arrow.up", "up", browser.neighbor(.up))
                Divider().frame(height: 18)
                destination("下一个", "arrow.down", "down", browser.neighbor(.down))
                Divider().frame(height: 18)
                destination("切回", "arrow.left.arrow.right", "previous", browser.previous)
            }
            .shortcutSurface(interactive: false)
        }
        .buttonStyle(PadPressStyle())
    }

    private func destination(_ label: String, _ icon: String, _ id: String, _ target: PadCodexThread?) -> some View {
        Button {
            if let target { navigate(target) }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                Text(label).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(width: 48, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(target?.title ?? "无可用会话")
        .accessibilityIdentifier("yunpad.chat." + id)
        .opacity(target == nil ? 0.38 : 1)
        .disabled(target == nil || browser.opening != nil || browser.loading)
    }
}

private enum ShortcutAppearance {
    static let icons = [
        ("command", "命令"), ("star.fill", "星标"), ("bolt.fill", "闪电"),
        ("heart.fill", "爱心"), ("bookmark.fill", "书签"), ("flag.fill", "旗帜"),
        ("keyboard", "键盘"), ("terminal", "终端"), ("chevron.left.forwardslash.chevron.right", "代码"),
        ("bubble.left.fill", "会话"), ("square.and.pencil", "编辑"), ("doc.on.doc", "复制"),
        ("folder.fill", "文件夹"), ("photo", "图片"), ("camera.fill", "相机"),
        ("play.fill", "播放"), ("music.note", "音乐"), ("mic.fill", "麦克风"),
        ("globe", "网络"), ("magnifyingglass", "搜索"), ("paperplane.fill", "发送"),
        ("arrow.clockwise", "刷新"), ("gearshape.fill", "设置"), ("moon.fill", "月亮")
    ]
    static let colors: [(String, String, Color)] = [
        ("indigo", "靛蓝", .indigo), ("blue", "蓝色", .blue), ("teal", "青色", .teal),
        ("green", "绿色", .green), ("orange", "橙色", .orange), ("red", "红色", .red),
        ("pink", "粉色", .pink), ("purple", "紫色", .purple), ("gray", "灰色", .gray)
    ]
}

extension PadShortcut {
    var displayIcon: String {
        guard let iconID, UIImage(systemName: iconID) != nil else { return "command" }
        return iconID
    }

    var displayColor: Color {
        if let colorID, colorID.hasPrefix("#"), colorID.count == 7,
           let rgb = UInt32(colorID.dropFirst(), radix: 16) {
            return Color(.sRGB, red: Double(rgb >> 16) / 255,
                         green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        return ShortcutAppearance.colors.first { $0.0 == colorID }?.2 ?? .indigo
    }
}

private struct ShortcutAppearancePicker: View {
    @Binding var draft: PadShortcut
    @AppStorage(ActionPalette.storageKey) private var palette = ActionPalette.colorful
    @Environment(\.self) private var environment

    private var customColor: Binding<Color> {
        Binding(get: { draft.displayColor }, set: { color in
            let value = color.resolve(in: environment)
            let channels = [value.red, value.green, value.blue].map {
                Int((max(0, min(1, $0)) * 255).rounded())
            }
            draft.colorID = String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
        })
    }

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 6)]

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: draft.displayIcon).actionIcon(draft.displayColor)
                    Text(draft.title.isEmpty ? "快捷键" : draft.title)
                    Spacer()
                    Text(draft.legend).foregroundStyle(.secondary)
                }
            } header: {
                Text("按钮预览")
            } footer: {
                if palette != .colorful {
                    Text("当前使用「\(palette.title)」。所选颜色会保留，切回「多彩」后显示。")
                }
            }
            Section("颜色") {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(ShortcutAppearance.colors, id: \.0) { choice in
                        let selected = (draft.colorID ?? "indigo") == choice.0
                        Button { draft.colorID = choice.0 } label: {
                            Circle().fill(choice.2)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                            .foregroundStyle(.white).shadow(radius: 1)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(choice.1)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                HStack {
                    Text("自定义颜色")
                    if let code = draft.colorID, code.hasPrefix("#") {
                        Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    ColorPicker("自定义颜色", selection: customColor, supportsOpacity: false)
                        .labelsHidden()
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("yunpad.shortcuts.color")
                }
            }
            Section("图标") {
                NavigationLink {
                    ShortcutSymbolPicker(selection: $draft.iconID, color: draft.displayColor)
                } label: {
                    HStack {
                        Label("搜索全部 SF Symbols", systemImage: "magnifyingglass")
                        Spacer()
                        Text(draft.displayIcon).lineLimit(1).truncationMode(.middle)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("yunpad.shortcuts.symbols")
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(ShortcutAppearance.icons, id: \.0) { choice in
                        let selected = draft.displayIcon == choice.0
                        Button { draft.iconID = choice.0 } label: {
                            Image(systemName: choice.0)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(selected ? draft.displayColor : Color.primary)
                                .frame(width: 44, height: 44)
                                .background(selected ? draft.displayColor.opacity(0.13) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 12).stroke(draft.displayColor, lineWidth: 1.5)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(choice.1)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .navigationTitle("图标与颜色")
        .navigationBarTitleDisplayMode(.inline)
    }
}
