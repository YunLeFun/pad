import AppKit
import PadHostCore
import SwiftUI

/// Root view for YunPadMac's menu bar popover.
struct YunPadPopover: View {
    let server: PadLANServer
    let permissions: PermissionMonitor
    @Binding var localNetworkOnly: Bool
    let isFloatingPadVisible: Bool
    let onToggleFloatingPad: () -> Void
    let onFocusPairingPanel: () -> Void
    let onFocusReminderPanel: () -> Void
    let onQuit: () -> Void

    @State private var isPopoverVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: YunPadTheme.sectionSpacing) {
            PopoverHeader(
                isFloatingPadVisible: isFloatingPadVisible,
                onToggleFloatingPad: onToggleFloatingPad,
                onRefreshPermissions: { permissions.refresh() },
                onOpenAccessibilitySettings: { PermissionMonitor.openAccessibilitySettings() },
                onOpenScreenCaptureSettings: { PermissionMonitor.openScreenCaptureSettings() },
                onQuit: onQuit
            )

            popoverBody

            Divider()
                .opacity(0.6)

            PopoverFooter(onQuit: onQuit)
        }
        .padding(YunPadTheme.popoverPadding)
        .frame(width: YunPadTheme.popoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            isPopoverVisible = true
            permissions.refresh()
        }
        .onDisappear {
            isPopoverVisible = false
            permissions.stopPolling()
        }
    }

    private var popoverBody: some View {
        VStack(alignment: .leading, spacing: YunPadTheme.sectionSpacing) {
            approvalBanners

            ConnectionHero(
                server: server,
                isPopoverVisible: isPopoverVisible
            )

            if !permissions.accessibilityGranted {
                PermissionStrip(permissions: permissions)
            }

            QuickActions(
                server: server,
                localNetworkOnly: $localNetworkOnly
            )

            QuickTriggerBar(server: server)

            if permissions.accessibilityGranted {
                PermissionStrip(permissions: permissions)
            }

            TrustedDevicesSection(server: server)

            DiagnosticsSection(server: server)
        }
    }

    @ViewBuilder
    private var approvalBanners: some View {
        if let pending = server.pendingDevice {
            pendingBanner(
                icon: "lock.badge.clock",
                tint: .orange,
                title: "待授权配对：\(YunPadFormatters.sanitizedDeviceName(pending.name, maxLength: 18))",
                detail: "请在悬浮确认窗口核对设备码 \(YunPadFormatters.formattedShortCode(pending.shortCode))",
                accessibilityLabel: "查看设备配对请求",
                action: onFocusPairingPanel
            )
        }

        if let reminder = server.bluetoothReminder, !reminder.approved {
            pendingBanner(
                icon: "bell.badge.fill",
                tint: YunPadTheme.brandCobalt,
                title: "后台智能提醒蓝牙配对",
                detail: "请在悬浮确认窗口核对蓝牙码 \(YunPadFormatters.formattedShortCode(reminder.code))",
                accessibilityLabel: "查看蓝牙配对请求",
                action: onFocusReminderPanel
            )
        }
    }

    private func pendingBanner(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("查看", action: action)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .accessibilityLabel(accessibilityLabel)
        }
        .padding(9)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}
