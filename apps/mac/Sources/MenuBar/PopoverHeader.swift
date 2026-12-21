import AppKit
import PadProtocol
import SwiftUI

/// Compact brand header for the menu bar popover with floating pad toggle, palette selector, and overflow actions.
struct PopoverHeader: View {
    let isFloatingPadVisible: Bool
    let onToggleFloatingPad: () -> Void
    let onRefreshPermissions: () -> Void
    let onOpenAccessibilitySettings: () -> Void
    let onOpenScreenCaptureSettings: () -> Void
    let onQuit: () -> Void

    @AppStorage(PadActionPalette.storageKey) private var paletteRaw = PadActionPalette.colorful.rawValue

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .accessibilityHidden(true)

            Text("云板")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            Button(action: onToggleFloatingPad) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 13.5, weight: isFloatingPadVisible ? .semibold : .regular))
                    .foregroundStyle(isFloatingPadVisible ? YunPadTheme.brandCobalt : .secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFloatingPadVisible ? "隐藏悬浮云板" : "显示悬浮云板")
            .accessibilityLabel(isFloatingPadVisible ? "隐藏悬浮云板" : "显示悬浮云板")

            Menu {
                Button {
                    onToggleFloatingPad()
                } label: {
                    Label(
                        isFloatingPadVisible ? "隐藏悬浮云板" : "显示悬浮云板",
                        systemImage: "macwindow.on.rectangle"
                    )
                }

                Picker("按钮配色", selection: $paletteRaw) {
                    ForEach(PadActionPalette.allCases, id: \.self) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                .pickerStyle(.inline)

                Divider()

                Button {
                    onRefreshPermissions()
                } label: {
                    Label("重新检查权限", systemImage: "arrow.clockwise")
                }

                Divider()

                Button {
                    onOpenAccessibilitySettings()
                } label: {
                    Label("打开辅助功能设置…", systemImage: "hand.raised")
                }

                Button {
                    onOpenScreenCaptureSettings()
                } label: {
                    Label("打开屏幕录制设置…", systemImage: "rectangle.dashed.badge.record")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
            .accessibilityLabel("更多操作")
        }
    }
}
