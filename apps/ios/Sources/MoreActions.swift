import PadClientCore
import PadProtocol
import SwiftUI

/// Layout identity is separate from the command, which may depend on the foreground app.
struct QuickAction: Identifiable {
    let id: String
    let button: PadDeckButton
    let tint: Color

    private static func categoryColor(_ id: String) -> Color {
        switch PadActionColorToken.categoryColor(for: id) {
        case .red: .red
        case .teal: .teal
        case .indigo: .indigo
        case .orange: .orange
        case .green: .green
        case .pink: .pink
        case .purple: .purple
        case .gray: .gray
        case .accent: .accentColor
        case .primary: .primary
        case .blue: .blue
        case .hex(let rgb):
            Color(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }
    }
    let supported: Bool

    init(_ button: PadDeckButton, tint: Color? = nil, slot: String? = nil, supported: Bool = true) {
        self.id = slot ?? button.id
        self.button = button
        self.tint = tint ?? Self.categoryColor(button.id)
        self.supported = supported
    }

    static func catalog(deck: [PadDeckButton], terminal: Bool, extended: Bool, connected: Bool, wakeDisplay: Bool, sleepControl: Bool,
                        frontmostBundleID: String?, shortcuts: [PadShortcut]) -> [Self] {
        func chord(_ id: String, _ title: String, _ symbol: String,
                   _ key: PadKeyCode, _ modifiers: PadModifierFlags = .command,
                   sensitive: Bool = false) -> Self {
            let shortcut = PadShortcut(title: title, key: key, modifiers: modifiers)
            return Self(shortcut: shortcut, id: id, symbol: symbol,
                        sensitive: sensitive, extended: extended)
        }

        var items = [Self(PadDeckProfile.paste)]
        if let shiftTab = deck.first(where: { $0.id == "shift-tab" }) {
            items.append(Self(shiftTab))
        }
        if let shift = deck.first(where: { $0.id == "bare-shift" }) {
            items.append(Self(shift))
        }
        if let line = deck.first(where: { $0.id == "shift-return" }) {
            items.append(Self(line))
        }
        items += [
            Self(PadDeckProfile.cut, supported: PadDeckProfile.isSupported(PadDeckProfile.cut, extendedKeys: extended)),
            Self(PadDeckProfile.redo, supported: PadDeckProfile.isSupported(PadDeckProfile.redo, extendedKeys: extended)),
            chord("find", "查找", "magnifyingglass", .f),
            chord("save", "保存", "square.and.arrow.down", .s),
            chord("new-chat", "新建会话", "square.and.pencil", .n),
            chord("new-tab", "新建标签", "plus.square.on.square", .t),
            chord("restore-tab", "恢复标签", "clock.arrow.circlepath", .t, [.command, .shift]),
            Self(PadDeckProfile.closeTab, supported: PadDeckProfile.isSupported(PadDeckProfile.closeTab, extendedKeys: extended)),
            chord("spotlight", "聚焦搜索", "sparkle.magnifyingglass", .space),
            chord("lock-screen", "锁屏", "lock.fill", .q, [.control, .command], sensitive: true),
            Self(PadDeckButton(id: "sleep-display", title: "熄屏", subtitle: "仅显示器",
                               systemImage: "display", command: .sleepDisplay),
                 tint: .indigo, supported: sleepControl),
            Self(PadDeckButton(id: "wake-display", title: connected ? "亮屏" : "唤醒 Mac", subtitle: connected ? "点亮屏幕" : "唤醒并重连",
                               systemImage: "sun.max.fill", command: .wakeDisplay),
                 tint: .orange, supported: wakeDisplay),
            Self(PadDeckButton(id: "sleep-mac", title: "睡眠", subtitle: "整台 Mac",
                               systemImage: "moon.fill", command: .sleepMac, style: .destructive),
                 tint: .purple, supported: sleepControl)
        ]
        if frontmostBundleID?.lowercased() == PadAppProfile.codexBundleID {
            items.append(Self(PadStripItem.focusButton))
        }
        if let alternate = deck.first(where: { $0.id == (terminal ? "escape" : "interrupt") }) {
            items.append(Self(alternate, slot: "context-key"))
        }
        items += PadAppProfile.matchingShortcuts(shortcuts, frontmostBundleID: frontmostBundleID).map {
            Self(shortcut: $0, id: "custom-\($0.id.uuidString)", symbol: $0.displayIcon,
                 sensitive: true, extended: extended)
        }
        return items
    }

    static func mainPanel(deck: [PadDeckButton], terminal: Bool, extended: Bool, connected: Bool, wakeDisplay: Bool, sleepControl: Bool,
                          bundle: String?, shortcuts: [PadShortcut]) -> [Self] {
        let primary = PadMainPanel.defaults.compactMap { slot -> Self? in
            let id = switch slot {
            case "escape" where terminal: "interrupt"
            case "undo-voice" where terminal: "clear-line"
            default: slot
            }
            guard let button = deck.first(where: { $0.id == id }) else { return nil }
            return Self(button, slot: slot)
        }
        return primary + catalog(deck: deck, terminal: terminal, extended: extended, connected: connected, wakeDisplay: wakeDisplay, sleepControl: sleepControl,
                                 frontmostBundleID: bundle, shortcuts: shortcuts)
    }

    private init(shortcut: PadShortcut, id: String, symbol: String,
                 sensitive: Bool, extended: Bool) {
        let key = PadDeckButton(id: id, title: shortcut.title, subtitle: shortcut.legend,
                                systemImage: symbol,
                                command: .keyTap(keyCode: shortcut.key, modifiers: shortcut.modifiers,
                                                 emitModifierFlagsChanged: true),
                                style: sensitive ? .destructive : .standard)
        self.init(key, tint: id.hasPrefix("custom-") ? shortcut.displayColor : nil, supported: shortcut.command(extendedKeys: extended) != nil)
    }
}

private extension PadActionCategory {
    var title: String {
        switch self {
        case .editing: "文本编辑"
        case .input: "输入与控制"
        case .tabs: "会话与标签"
        case .system: "Mac 系统"
        case .custom: "自定义"
        }
    }
}

struct QuickActionGrid<Cell: View>: View {
    let ids: [String]
    private let spacing: CGFloat = 8
    @ViewBuilder let cell: (String) -> Cell

    @AppStorage("yunpad.groupQuickActions") private var grouped = true
    @State private var collapsed: Set<PadActionCategory> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var columns: [GridItem] {
        if UIDevice.current.userInterfaceIdiom == .phone, verticalSizeClass != .compact {
            let count = typeSize.isAccessibilitySize ? 2 : (typeSize > .large ? 3 : 4)
            return Array(repeating: GridItem(.flexible(minimum: 44), spacing: spacing), count: count)
        }
        let minimum: CGFloat = typeSize.isAccessibilitySize ? 160 : (typeSize > .large ? 112 : 88)
        return [GridItem(.adaptive(minimum: minimum), spacing: spacing)]
    }

    var body: some View {
        if grouped {
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(PadActionCategory.groups(for: ids)) { group in
                    let closed = collapsed.contains(group.id)
                    VStack(spacing: 2) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                                if closed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(group.id.title).font(.subheadline.weight(.semibold))
                                Text(group.items.count, format: .number)
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold()).foregroundStyle(.secondary)
                                    .rotationEffect(.degrees(closed ? 0 : 90))
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(closed ? "已收起" : "已展开")
                        .accessibilityIdentifier("yunpad.category.\(group.id.rawValue)")
                        if !closed { grid(group.items) }
                    }
                }
            }
        } else {
            grid(ids)
        }
    }

    private func grid(_ items: [String]) -> some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(items, id: \.self) { id in cell(id) }
        }
    }
}

extension PadTouchpadTool {
    var iconColor: Color { self == .airMouse ? .orange : .purple }

    var title: String {
        switch self {
        case .liveView: "看屏"
        case .capture: "截屏"
        case .airMouse: "飞鼠"
        }
    }

    var symbol: String {
        switch self {
        case .liveView: "play.display"
        case .capture: "camera.viewfinder"
        case .airMouse: "gyroscope"
        }
    }
}

struct ToolPlacementSection: View {
    @Binding var tools: PadActionLayout

    var body: some View {
        Section {
            ForEach(tools.order.compactMap(PadTouchpadTool.init(rawValue:)), id: \.self) { tool in
                let id = tool.rawValue
                let pinned = !tools.hidden.contains(id)
                HStack(spacing: 10) {
                    Button {
                        if pinned { tools.hidden.insert(id) } else { tools.hidden.remove(id) }
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin.slash")
                            .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(tool.title)
                    .accessibilityValue(pinned ? "已固定到触控板" : "仅在更多功能显示")
                    .accessibilityIdentifier("yunpad.tools.pin.\(id)")
                    Image(systemName: tool.symbol).actionTint(tool.iconColor).frame(width: 24)
                    Text(tool.title)
                    Spacer()
                    Text(pinned ? "已固定" : "仅更多").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onMove { offsets, target in
                var updated = tools
                updated.order.move(fromOffsets: offsets, toOffset: target)
                tools = updated
            }
        } header: {
            Text("触控板右上角")
        } footer: {
            Text("点图钉固定或收起，拖动手柄调整顺序。可以全部收起，三个工具始终可在「更多功能」使用。")
        }
    }
}

struct MoreActions<Gestures: View, Volume: View>: View {
    let deck: [PadDeckButton]
    let terminal: Bool
    let connected: Bool
    let extendedKeys: Bool
    var frontmostAppName: String? = nil
    var frontmostBundleID: String? = nil
    @Binding var mainPanel: PadMainPanel
    @Binding var saved: PadActionLayout
    @Binding var shortcuts: [PadShortcut]
    @Binding var tools: PadActionLayout
    let client: PadLANClient
    let openTool: (PadTouchpadTool) -> Void
    @State private var toolDraft = PadTouchpadTool.defaults
    @State private var airMouse = AirMouseController()
    let run: (PadDeckButton) -> Void
    @ViewBuilder let volume: () -> Volume
    @ViewBuilder let gestures: () -> Gestures

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("yunpad.groupQuickActions") private var grouped = true
    @State private var editing = false
    @State private var draft = PadActionLayout()

    var body: some View {
        let actions = QuickAction.catalog(deck: deck, terminal: terminal, extended: extendedKeys,
                                          connected: client.isConnected, wakeDisplay: client.canWakeMac, sleepControl: client.supportsSleepControl,
                                          frontmostBundleID: frontmostBundleID, shortcuts: shortcuts)
        let ids = actions.map(\.id)
        let activeIDs = Set(ids)
        let knownIDs = activeIDs.union([PadStripItem.focusButton.id])
            .union(shortcuts.filter(\.isValid).map { "custom-\($0.id.uuidString)" })
        let byID = Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let layout = saved.resolved(available: ids)
        NavigationStack {
            Group {
                if editing {
                    editor(ids: ids, catalog: byID)
                } else {
                    panel(layout.visible, catalog: byID)
                }
            }
            .navigationTitle(editing ? "排列快捷操作" : "更多功能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editing ? "取消" : "编辑") {
                        toolDraft = tools
                        draft = layout
                        editing.toggle()
                    }
                    .accessibilityIdentifier("yunpad.more.edit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if editing {
                            let merged = saved.merging(active: draft, activeIDs: activeIDs, knownIDs: knownIDs)
                            tools = toolDraft
                            saved = merged
                            editing = false
                        } else {
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("yunpad.more.done")
                }
            }
        }
    }

    private func panel(_ ids: [String], catalog: [String: QuickAction]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("触控板工具").font(.subheadline.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 180 : 86), spacing: 10)], spacing: 10) {
                    ForEach(tools.order, id: \.self) { id in
                        if let tool = PadTouchpadTool(rawValue: id) {
                            if tool == .airMouse, let session = client.activeSessionID, connected {
                                AirMouseHoldControl(controller: airMouse, client: client, sessionID: session, expanded: true)
                                    .accessibilityIdentifier("yunpad.more.airMouse")
                            } else {
                                Button { openTool(tool) } label: {
                                    ToolTile(tool: tool)
                                }
                                .buttonStyle(PadPressStyle())
                                .disabled(!connected || tool == .airMouse)
                                .opacity(connected ? 1 : 0.5)
                                .accessibilityIdentifier("yunpad.more.\(id)")
                            }
                        }
                    }
                }
                if ids.isEmpty {
                    ContentUnavailableView("快捷操作已隐藏", systemImage: "eye.slash",
                                           description: Text("点左上角「编辑」重新显示。"))
                } else {
                    HStack {
                        Button {
                            grouped.toggle()
                        } label: {
                            Label(grouped ? "按分类" : "平铺", systemImage: grouped ? "rectangle.3.group" : "square.grid.3x3")
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: 44)
                        }
                        .accessibilityHint(grouped ? "切换到平铺视图" : "按分类显示快捷操作")
                        .accessibilityIdentifier("yunpad.more.grouping")
                        Spacer()
                        Text("长按固定到主面板").font(.caption).foregroundStyle(.secondary)
                    }
                    QuickActionGrid(ids: ids) { id in
                        if let item = catalog[id] {
                            let pinned = mainPanel.order.contains(item.id)
                            tile(item)
                                .overlay(alignment: .topTrailing) {
                                    if pinned {
                                        Image(systemName: "pin.fill")
                                            .font(.caption2).foregroundStyle(.secondary)
                                            .padding(8).allowsHitTesting(false)
                                    }
                                }
                                .contextMenu {
                                    Button(pinned ? "从主面板移除" : "固定到主面板",
                                           systemImage: pinned ? "pin.slash" : "pin") {
                                        mainPanel.toggle(item.id)
                                        HapticEngine.shared.play(.caretTick)
                                    }
                                    .accessibilityIdentifier("yunpad.pin.\(item.id)")
                                }
                        }
                    }
                    if !connected {
                        Text(client.canWakeMac ? "可尝试唤醒上次连接的 Mac。其他操作需先连接。" : "连接 Mac 后可使用快捷操作。").font(.footnote).foregroundStyle(.secondary)
                    } else if ids.contains(where: { catalog[$0]?.supported == false }) {
                        Text("部分按键需要更新 Mac 端云板。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                volume()
                VStack(spacing: 0) {
                    NavigationLink {
                        ShortcutSettings(
                            shortcuts: $shortcuts,
                            frontmostAppName: frontmostAppName,
                            frontmostBundleID: frontmostBundleID
                        )
                    } label: {
                        link("自定义快捷键", symbol: "command")
                    }
                    Divider().padding(.leading, 60)
                    NavigationLink {
                        Form { gestures() }.navigationTitle("触控与手势")
                    } label: {
                        link("触控与手势", symbol: "hand.tap")
                    }
                }
                .buttonStyle(.plain)
                .panelCard()
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func link(_ title: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).actionIcon(symbol == "command" ? .indigo : .orange)
            Text(title)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    private func tile(_ item: QuickAction) -> some View {
        let key = item.button
        let enabled = item.supported && (connected || key.command == .wakeDisplay)
        let isWindows = PadActionVisuals.isWindowsBundleID(frontmostBundleID)
        let displayedSubtitle = PadActionVisuals.adaptedLegend(key.subtitle, isWindows: isWindows)
            .replacingOccurrences(of: "↩", with: "⏎")
        return Button {
            run(key)
        } label: {
            VStack(spacing: 3) {
                glyph(item)
                Text(key.title).font(.subheadline.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
                Text(displayedSubtitle)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 86 : 76)
            .padding(.vertical, 4)
            .padding(.horizontal, 3)
            .panelCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
        .disabled(!enabled)
        .opacity(connected && !item.supported ? 0.5 : 1)
        .accessibilityLabel("\(key.title)，\(displayedSubtitle)")
        .accessibilityIdentifier("yunpad.deck.\(key.id)")
    }

    private func glyph(_ item: QuickAction) -> some View {
        Image(systemName: item.button.systemImage)
            .actionIcon(item.tint)
    }

    private func editor(ids: [String], catalog: [String: QuickAction]) -> some View {
        List {
            ToolPlacementSection(tools: $toolDraft)
            Section {
                ForEach(draft.order, id: \.self) { id in
                    if let item = catalog[id] {
                        let hidden = draft.hidden.contains(id)
                        HStack(spacing: 12) {
                            Button {
                                if hidden { draft.hidden.remove(id) } else { draft.hidden.insert(id) }
                            } label: {
                                Image(systemName: hidden ? "eye.slash" : "eye")
                                    .foregroundStyle(hidden ? Color.secondary : Color.accentColor)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel((hidden ? "显示" : "隐藏") + item.button.title)
                            .accessibilityIdentifier("yunpad.more.visibility.\(id)")
                            glyph(item)
                            Text(item.button.title)
                                .foregroundStyle(hidden ? .secondary : .primary)
                            Spacer()
                            if grouped {
                                Text(PadActionCategory(actionID: id).title)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onMove { draft.order.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("拖动右侧手柄排序，点眼睛显示或隐藏")
            } footer: {
                Text(grouped ? "每组的第一个可见按键决定分组顺序。组内按此列表排列。隐藏不会删除快捷键。" : "排序和隐藏同步到按键网格。隐藏不会删除快捷键。")
            }
            Button("恢复默认排列") {
                toolDraft = PadTouchpadTool.defaults
                draft = PadActionLayout().resolved(available: ids)
            }
                .accessibilityIdentifier("yunpad.more.reset")
        }
        .environment(\.editMode, .constant(.active))
    }
}

struct ToolTile: View {
    let tool: PadTouchpadTool
    var active = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: tool.symbol)
                .actionIcon(tool.iconColor)
            Text(tool == .airMouse ? (active ? "移动中" : "按住飞鼠") : tool.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(active ? Color.accentColor.opacity(0.18) : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
    }
}
