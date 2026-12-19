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
        "指针模式下，在右侧上下箭头附近用单指滑动，或双指落下后直接滑动。", "开启编程手势后，按住一指，再用另一指轻点右侧发送 Tab。",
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
    @Binding var autoCodex: Bool
    @Binding var editing: Bool
    let editPanel: () -> Void
    let chips: [PadStripItem]
    @State private var naming = false
    @State private var copying = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        Menu {
            Picker("切换布局", selection: Binding(get: { layouts.selected }, set: { layouts.select($0) })) {
                ForEach(layouts.items) { Text($0.name).tag($0.id) }
            }.pickerStyle(.inline)
            Toggle("自动切换 Codex 布局", isOn: $autoCodex)
                .accessibilityIdentifier("yunpad.layouts.autoCodex")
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
            Image(systemName: "rectangle.3.group")
                .frame(minWidth: 44, minHeight: 44)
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
                    let base = layout.id == PadLayouts.codexID ? PadLayouts.codexStrip : PadActionLayout()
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
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
    }
}

struct CodexChatSwitcher: View {
    let client: PadLANClient
    let session: UUID
    let openLiveView: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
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
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { dismiss() }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("刷新", systemImage: "arrow.clockwise") {
                                client.requestCodexThreads(session: session)
                            }.disabled(busy)
                        }
                    }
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
        let groups = PadCodexProject.groups(browser.displayedThreads, matching: query,
                                            currentID: browser.position?.id)
        return List {
            if let message = browser.error {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if query.isEmpty && browser.current == nil {
                Text(browser.position == nil ? "选择一条会话作为项目内切换的起点。" : "未识别到 Mac 当前会话，按上次打开的位置切换。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(groups) { group in
                let currentProject = browser.position?.projectID == group.id
                let isOpen = !query.isEmpty || (!collapsed.contains(group.id)
                    && (browser.position == nil || currentProject || expanded.contains(group.id)))
                Section {
                    if isOpen {
                        ForEach(group.threads) { thread in row(thread) }
                    }
                } header: {
                    Button {
                        if isOpen {
                            expanded.remove(group.id)
                            collapsed.insert(group.id)
                        } else {
                            collapsed.remove(group.id)
                            expanded.insert(group.id)
                        }
                    } label: {
                        HStack {
                            Label(group.name, systemImage: currentProject ? "folder.fill" : "folder")
                            Spacer()
                            Text(group.threads.count, format: .number)
                            if query.isEmpty {
                                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(!query.isEmpty)
                    .textCase(nil)
                }
            }
            if groups.isEmpty && !browser.loading && browser.error == nil {
                ContentUnavailableView(query.isEmpty ? "没有本地会话" : "未找到匹配的会话",
                                       systemImage: "bubble.left.and.bubble.right")
            }
            if browser.loading {
                ProgressView("正在读取 Mac 上的会话").frame(maxWidth: .infinity)
            } else if browser.hasMore {
                Button(query.isEmpty ? "加载更早的会话" : "加载更多并继续搜索") {
                    client.requestCodexThreads(session: session, more: true)
                }.disabled(busy)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ thread: PadCodexThread) -> some View {
        let selected = browser.current?.id == thread.id
        return Button {
            client.openCodexThread(thread, session: session)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(thread.title).fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(selected ? Color.accentColor : .primary).lineLimit(2)
                    HStack {
                        if !selected && thread.id == browser.position?.id { Text("上次打开").foregroundStyle(.tint) }
                        Text(thread.updatedAt, format: .dateTime.year().month().day().hour().minute())
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if browser.opening == thread.id { ProgressView() }
                else if selected { Label("当前", systemImage: "checkmark.circle.fill").font(.caption.bold()).foregroundStyle(.tint) }
                else { Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary) }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected ? Color.accentColor.opacity(0.11) : Color(.secondarySystemGroupedBackground))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(busy || selected)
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
                        Text(anchor?.project ?? "选择项目")
                        if browser.loadingProject {
                            ProgressView().controlSize(.mini)
                        } else if let index = rows.firstIndex(where: { $0.id == anchor?.id }) {
                            Text("\(index + 1)/\(rows.count)").monospacedDigit().fixedSize()
                        }
                    }.font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(width: 104, height: 44)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityIdentifier("yunpad.chat.switch")
            destination("上一个", "arrow.up", "up", browser.neighbor(.up))
            destination("下一个", "arrow.down", "down", browser.neighbor(.down))
            destination("切回", "arrow.left.arrow.right", "previous", browser.previous)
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
            .frame(width: 46, height: 44)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel(label)
        .accessibilityValue(target?.title ?? "无可用会话")
        .accessibilityIdentifier("yunpad.chat." + id)
        .opacity(target == nil ? 0.38 : 1)
        .disabled(target == nil || browser.opening != nil || browser.loading)
    }
}
