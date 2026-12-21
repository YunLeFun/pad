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

    static func catalog(deck: [PadDeckButton], terminal: Bool, extended: Bool,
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
            chord("spotlight", "聚焦搜索", "sparkle.magnifyingglass", .space)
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

    static func mainPanel(deck: [PadDeckButton], terminal: Bool, extended: Bool,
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
        return primary + catalog(deck: deck, terminal: terminal, extended: extended,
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
    @State private var editing = false
    @State private var draft = PadActionLayout()

    var body: some View {
        let actions = QuickAction.catalog(deck: deck, terminal: terminal, extended: extendedKeys,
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
                    panel(layout.visible.compactMap { byID[$0] })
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

    private func panel(_ actions: [QuickAction]) -> some View {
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
                if actions.isEmpty {
                    ContentUnavailableView("快捷操作已隐藏", systemImage: "eye.slash",
                                           description: Text("点左上角「编辑」重新显示。"))
                } else {
                    HStack {
                        Text("快捷操作").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("长按固定到主面板").font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 200 : 100),
                                                spacing: 10)], spacing: 10) {
                        ForEach(actions) { item in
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
                        Text("连接 Mac 后可使用快捷操作。").font(.footnote).foregroundStyle(.secondary)
                    } else if actions.contains(where: { !$0.supported }) {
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
        return Button {
            guard connected, item.supported else { return }
            run(key)
        } label: {
            VStack(spacing: 5) {
                glyph(item)
                Text(key.title).font(.subheadline.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
                Text(key.subtitle.replacingOccurrences(of: "↩", with: "⏎"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 86)
            .padding(.vertical, 4)
            .padding(.horizontal, 3)
            .panelCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
        .disabled(!connected || !item.supported)
        .opacity(connected && !item.supported ? 0.5 : 1)
        .accessibilityLabel("\(key.title)，\(key.subtitle)")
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
                        }
                    }
                }
                .onMove { draft.order.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("拖动右侧手柄排序，点眼睛显示或隐藏")
            } footer: {
                Text("仅调整「更多功能」。隐藏不会删除快捷键。")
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
