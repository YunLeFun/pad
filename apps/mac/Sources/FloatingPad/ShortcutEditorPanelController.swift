import AppKit
import PadProtocol
import SwiftUI

/// Standard activating utility panel for creating or editing custom shortcuts with full IME support.
/// Saves and restores the previously active external app so keystrokes never silently drift to YunPad.
@MainActor
final class ShortcutEditorPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var previousApplication: NSRunningApplication?

    func present(
        existing: PadShortcut? = nil,
        frontmostAppName: String?,
        frontmostBundleID: String?,
        anchorFrame: NSRect? = nil,
        onSave: @escaping @MainActor (PadShortcut) -> Void
    ) {
        if let currentApp = NSWorkspace.shared.frontmostApplication,
           currentApp.bundleIdentifier?.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") != .orderedSame {
            previousApplication = currentApp
        }

        let view = ShortcutEditorView(
            existing: existing,
            frontmostAppName: frontmostAppName,
            frontmostBundleID: frontmostBundleID,
            onCancel: { [weak self] in self?.dismiss() },
            onSave: { [weak self] shortcut in
                onSave(shortcut)
                self?.dismiss()
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        if let panel {
            panel.title = existing == nil ? "新建自定义快捷键" : "编辑自定义快捷键"
            panel.contentView = hosting
            panel.setContentSize(size)
            position(panel, size: size, near: anchorFrame)
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = existing == nil ? "新建自定义快捷键" : "编辑自定义快捷键"
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.contentView = hosting
        newPanel.setContentSize(size)
        position(newPanel, size: size, near: anchorFrame)
        NSApp.activate()
        newPanel.makeKeyAndOrderFront(nil)
        panel = newPanel
    }

    func dismiss() {
        let appToRestore = previousApplication
        previousApplication = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        if let appToRestore, !appToRestore.isTerminated {
            appToRestore.activate()
        }
    }

    func windowWillClose(_ notification: Notification) {
        let appToRestore = previousApplication
        previousApplication = nil
        panel = nil
        if let appToRestore, !appToRestore.isTerminated {
            appToRestore.activate()
        }
    }

    private func position(_ panel: NSPanel, size: NSSize, near anchorFrame: NSRect?) {
        guard let anchorFrame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) }) ?? NSScreen.main else {
            panel.center()
            return
        }
        let visible = screen.visibleFrame
        let preferredX = anchorFrame.midX - size.width / 2
        let preferredY = anchorFrame.maxY + 12 + size.height <= visible.maxY
            ? anchorFrame.maxY + 12
            : anchorFrame.minY - size.height - 12
        let clampedX = min(max(preferredX, visible.minX), max(visible.minX, visible.maxX - size.width))
        let clampedY = min(max(preferredY, visible.minY), max(visible.minY, visible.maxY - size.height))
        panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
    }
}

private struct ShortcutEditorView: View {
    let existing: PadShortcut?
    let frontmostAppName: String?
    let frontmostBundleID: String?
    let onCancel: @MainActor () -> Void
    let onSave: @MainActor (PadShortcut) -> Void

    @Environment(\.self) private var environment
    @State private var title: String
    @State private var key: PadKeyCode
    @State private var useCommand: Bool
    @State private var useShift: Bool
    @State private var useOption: Bool
    @State private var useControl: Bool
    @State private var colorID: String
    @State private var iconID: String
    @State private var symbolSearch = ""
    @State private var scopedToCurrentApp: Bool

    init(
        existing: PadShortcut?,
        frontmostAppName: String?,
        frontmostBundleID: String?,
        onCancel: @escaping @MainActor () -> Void,
        onSave: @escaping @MainActor (PadShortcut) -> Void
    ) {
        self.existing = existing
        self.frontmostAppName = frontmostAppName
        self.frontmostBundleID = frontmostBundleID
        self.onCancel = onCancel
        self.onSave = onSave

        _title = State(initialValue: existing?.title ?? "")
        _key = State(initialValue: existing?.key ?? .k)
        let mods = existing?.modifiers ?? .command
        _useCommand = State(initialValue: mods.contains(.command))
        _useShift = State(initialValue: mods.contains(.shift))
        _useOption = State(initialValue: mods.contains(.option))
        _useControl = State(initialValue: mods.contains(.control))
        _colorID = State(initialValue: existing?.colorID ?? "indigo")
        _iconID = State(initialValue: PadActionVisuals.validSymbol(existing?.iconID))
        _scopedToCurrentApp = State(initialValue: existing != nil ? !(existing?.isGlobal ?? true) : false)
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { PadActionColorToken.from(colorID: colorID).swiftUIColor },
            set: { newColor in
                let resolved = newColor.resolve(in: environment)
                let channels = [resolved.red, resolved.green, resolved.blue].map {
                    Int((max(0, min(1, $0)) * 255).rounded())
                }
                colorID = String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
            }
        )
    }

    private var filteredSymbols: [(id: String, name: String)] {
        let query = symbolSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return PadActionVisuals.presetSymbols }
        var results = PadActionVisuals.presetSymbols.filter {
            $0.name.lowercased().contains(query) || $0.id.lowercased().contains(query)
        }
        // Allow using any valid SF Symbol name typed directly by the user.
        if NSImage(systemSymbolName: query, accessibilityDescription: nil) != nil,
           !results.contains(where: { $0.id == query }) {
            results.insert((query, query), at: 0)
        }
        return results
    }

    private var modifiers: PadModifierFlags {
        var flags: PadModifierFlags = []
        if useCommand { flags.insert(.command) }
        if useShift { flags.insert(.shift) }
        if useOption { flags.insert(.option) }
        if useControl { flags.insert(.control) }
        return flags
    }

    private var previewShortcut: PadShortcut {
        let targetBundle = scopedToCurrentApp ? (existing?.appBundleID ?? frontmostBundleID) : nil
        let targetName = scopedToCurrentApp ? (existing?.appName ?? frontmostAppName) : nil
        return PadShortcut(
            id: existing?.id ?? UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            key: key,
            modifiers: modifiers,
            appBundleID: targetBundle,
            appName: targetName,
            iconID: PadActionVisuals.validSymbol(iconID),
            colorID: colorID
        )
    }

    private var scopeLabel: String? {
        if let appName = existing?.appName, !appName.isEmpty {
            return appName
        }
        if let frontmostAppName, !frontmostAppName.isEmpty {
            return frontmostAppName
        }
        return existing?.appBundleID ?? frontmostBundleID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: PadActionVisuals.validSymbol(iconID))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PadActionColorToken.from(colorID: colorID).swiftUIColor)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "快捷键预览" : title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(previewShortcut.legend.isEmpty ? "请选择修饰键" : previewShortcut.legend)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("名称") {
                    TextField("例如：打开终端", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                }

                LabeledContent("按键") {
                    Picker("按键", selection: $key) {
                        ForEach(PadShortcut.keys, id: \.self) { code in
                            Text(PadShortcut.legends[code] ?? "").tag(code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }

                LabeledContent("修饰键") {
                    HStack(spacing: 6) {
                        modifierToggle("⌘", isOn: $useCommand)
                        modifierToggle("⇧", isOn: $useShift)
                        modifierToggle("⌥", isOn: $useOption)
                        modifierToggle("⌃", isOn: $useControl)
                    }
                }

                if let scopeLabel, (existing?.appBundleID ?? frontmostBundleID) != nil {
                    LabeledContent("生效范围") {
                        Picker("生效范围", selection: $scopedToCurrentApp) {
                            Text("全部应用").tag(false)
                            Text("仅 \(scopeLabel)").tag(true)
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("图标颜色")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if colorID.hasPrefix("#") {
                            Text(colorID)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        ColorPicker("自定义颜色", selection: customColorBinding, supportsOpacity: false)
                            .labelsHidden()
                            .help("选择任意自定义颜色")
                    }
                    HStack(spacing: 7) {
                        ForEach(PadActionColorToken.presetIDs, id: \.id) { choice in
                            Button {
                                colorID = choice.id
                            } label: {
                                Circle()
                                    .fill(choice.token.swiftUIColor)
                                    .frame(width: 22, height: 22)
                                    .overlay {
                                        if colorID == choice.id {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(choice.name)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("图标")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("搜索图标或 SF 名…", text: $symbolSearch)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 170)
                    }
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(filteredSymbols, id: \.id) { item in
                            let selected = iconID == item.id
                            Button {
                                iconID = item.id
                            } label: {
                                Image(systemName: item.id)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(selected ? PadActionColorToken.from(colorID: colorID).swiftUIColor : .primary)
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(
                                        selected ? PadActionColorToken.from(colorID: colorID).swiftUIColor.opacity(0.16) : Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(item.name)
                            .accessibilityLabel(item.name)
                        }
                    }
                }
            }

            HStack {
                Button("取消", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("保存") {
                    onSave(previewShortcut)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!previewShortcut.isValid)
            }
        }
        .padding(18)
        .frame(width: 344)
    }

    private func modifierToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(label, isOn: isOn)
            .toggleStyle(.button)
            .controlSize(.small)
    }
}
