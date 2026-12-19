import PadClientCore
import PadProtocol
import SwiftUI

/// Layout identity is separate from the command, which may depend on the foreground app.
private struct QuickAction: Identifiable {
    let id: String
    let button: PadDeckButton
    let tint: Color
    let supported: Bool

    init(_ button: PadDeckButton, tint: Color, slot: String? = nil, supported: Bool = true) {
        self.id = slot ?? button.id
        self.button = button
        self.tint = tint
        self.supported = supported
    }

    static func catalog(deck: [PadDeckButton], terminal: Bool, extended: Bool,
                        frontmostBundleID: String?, shortcuts: [PadShortcut]) -> [Self] {
        func chord(_ id: String, _ title: String, _ symbol: String, _ tint: Color,
                   _ key: PadKeyCode, _ modifiers: PadModifierFlags = .command,
                   sensitive: Bool = false) -> Self {
            let shortcut = PadShortcut(title: title, key: key, modifiers: modifiers)
            return Self(shortcut: shortcut, id: id, symbol: symbol, tint: tint,
                        sensitive: sensitive, extended: extended)
        }

        var items = [Self(PadDeckProfile.paste, tint: .teal)]
        if let shift = deck.first(where: { $0.id == "bare-shift" }) {
            items.append(Self(shift, tint: .indigo))
        }
        if let line = deck.first(where: { $0.id == "shift-return" }) {
            items.append(Self(line, tint: .purple))
        }
        items += [
            chord("cut", "剪切", "scissors", .orange, .x, sensitive: true),
            chord("redo", "重做", "arrow.uturn.forward", .mint, .z, [.command, .shift]),
            chord("find", "查找", "magnifyingglass", .blue, .f),
            chord("save", "保存", "square.and.arrow.down", .green, .s),
            chord("new-tab", "新建标签", "plus.square.on.square", .cyan, .t),
            chord("restore-tab", "恢复标签", "clock.arrow.circlepath", .indigo, .t, [.command, .shift]),
            chord("spotlight", "聚焦搜索", "sparkle.magnifyingglass", .pink, .space)
        ]
        if let alternate = deck.first(where: { $0.id == (terminal ? "escape" : "interrupt") }) {
            items.append(Self(alternate, tint: terminal ? .gray : .red, slot: "context-key"))
        }
        items += PadAppProfile.matchingShortcuts(shortcuts, frontmostBundleID: frontmostBundleID).map {
            Self(shortcut: $0, id: "custom-\($0.id.uuidString)", symbol: "command",
                 tint: .purple, sensitive: true, extended: extended)
        }
        return items
    }

    private init(shortcut: PadShortcut, id: String, symbol: String, tint: Color,
                 sensitive: Bool, extended: Bool) {
        let key = PadDeckButton(id: id, title: shortcut.title, subtitle: shortcut.legend,
                                systemImage: symbol,
                                command: .keyTap(keyCode: shortcut.key, modifiers: shortcut.modifiers,
                                                 emitModifierFlagsChanged: true),
                                style: sensitive ? .destructive : .standard)
        self.init(key, tint: tint, supported: shortcut.command(extendedKeys: extended) != nil)
    }
}

struct MoreActions<Gestures: View, Volume: View>: View {
    let deck: [PadDeckButton]
    let terminal: Bool
    let connected: Bool
    let extendedKeys: Bool
    var frontmostAppName: String? = nil
    var frontmostBundleID: String? = nil
    @Binding var shortcuts: [PadShortcut]
    var onLiveView: (() -> Void)? = nil
    var onScreenCapture: (() -> Void)? = nil
    let run: (PadDeckButton) -> Void
    @ViewBuilder let volume: () -> Volume
    @ViewBuilder let gestures: () -> Gestures

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("yunpad.moreLayout") private var layoutData = Data()
    @State private var editing = false
    @State private var draft = PadActionLayout()

    var body: some View {
        let actions = QuickAction.catalog(deck: deck, terminal: terminal, extended: extendedKeys,
                                          frontmostBundleID: frontmostBundleID, shortcuts: shortcuts)
        let ids = actions.map(\.id)
        let activeIDs = Set(ids)
        let knownIDs = activeIDs.union(shortcuts.filter(\.isValid).map { "custom-\($0.id.uuidString)" })
        let byID = Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = (try? JSONDecoder().decode(PadActionLayout.self, from: layoutData)) ?? PadActionLayout()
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
                        draft = layout
                        editing.toggle()
                    }
                    .accessibilityIdentifier("yunpad.more.edit")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if editing {
                            let merged = saved.merging(active: draft, activeIDs: activeIDs, knownIDs: knownIDs)
                            guard let data = try? JSONEncoder().encode(merged) else { return }
                            layoutData = data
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
                volume()
                if let onLiveView {
                    Button {
                        onLiveView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.display")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.indigo)
                                .frame(width: 36, height: 36)
                                .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("随身看屏")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("按应用实时查看画面并直接点控")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(PadPressStyle())
                    .disabled(!connected)
                    .opacity(connected ? 1 : 0.5)
                    .accessibilityIdentifier("yunpad.more.liveView")
                }
                if let onScreenCapture {
                    Button {
                        onScreenCapture()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.cyan)
                                .frame(width: 36, height: 36)
                                .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("远程截屏与标注")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("定格画面、点窗套框、画圈直贴")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(PadPressStyle())
                    .disabled(!connected)
                    .opacity(connected ? 1 : 0.5)
                    .accessibilityIdentifier("yunpad.more.capture")
                }
                if actions.isEmpty {
                    ContentUnavailableView("快捷操作已隐藏", systemImage: "eye.slash",
                                           description: Text("点左上角「编辑」重新显示。"))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 200 : 100),
                                                spacing: 10)], spacing: 10) {
                        ForEach(actions) { item in
                            tile(item)
                        }
                    }
                    if !connected {
                        Text("连接 Mac 后可使用快捷操作。").font(.footnote).foregroundStyle(.secondary)
                    } else if actions.contains(where: { !$0.supported }) {
                        Text("部分按键需要更新 Mac 端云板。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 0) {
                    NavigationLink {
                        ShortcutSettings(
                            shortcuts: $shortcuts,
                            frontmostAppName: frontmostAppName,
                            frontmostBundleID: frontmostBundleID
                        )
                    } label: {
                        link("自定义快捷键", symbol: "command", tint: .purple)
                    }
                    Divider().padding(.leading, 54)
                    NavigationLink {
                        Form { gestures() }.navigationTitle("触控与手势")
                    } label: {
                        link("触控与手势", symbol: "hand.tap", tint: .teal)
                    }
                }
                .buttonStyle(.plain)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func link(_ title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 26)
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
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(.vertical, 4)
            .padding(.horizontal, 3)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 19))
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
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(item.tint)
            .frame(width: 34, height: 34)
            .background(item.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }

    private func editor(ids: [String], catalog: [String: QuickAction]) -> some View {
        List {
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
            Button("恢复默认排列") { draft = PadActionLayout().resolved(available: ids) }
                .accessibilityIdentifier("yunpad.more.reset")
        }
        .environment(\.editMode, .constant(.active))
    }
}
