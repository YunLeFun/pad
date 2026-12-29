import AppKit
import PadHostCore
import SwiftUI

/// Primary status card summarizing connection state, foreground target app, and active sub-modes.
struct ConnectionHero: View {
    let server: PadLANServer
    let isPopoverVisible: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    private var isConnected: Bool {
        server.connectedDeviceName != nil
    }

    private var hasServiceError: Bool {
        !server.isRunning && server.lastError != nil
    }

    private var tintColor: Color? {
        if isConnected {
            YunPadTheme.brandCobalt
        } else if hasServiceError {
            .orange
        } else {
            nil
        }
    }

    var body: some View {
        ConnectionSurface(cornerRadius: YunPadTheme.heroCornerRadius, tint: tintColor) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ConnectionPulse(
                        isRunning: server.isRunning,
                        isConnected: isConnected,
                        isError: hasServiceError,
                        isPopoverVisible: isPopoverVisible
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(headlineText)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        statusSubtitle
                    }

                    Spacer(minLength: 0)
                }

                Divider()
                    .opacity(0.45)

                foregroundTargetRow

                if hasActiveSubModes {
                    VStack(spacing: 6) {
                        if server.isLiveViewActive {
                            activeModeRow(
                                icon: "eye.fill",
                                tint: .indigo,
                                title: "随身看屏中",
                                detail: server.liveViewTargetTitle ?? "桌面",
                                stopTitle: "停止",
                                stopAccessibilityLabel: "停止随身看屏",
                                onStop: { server.stopLiveView() }
                            )
                        }

                        if server.isFocusNavActive {
                            activeModeRow(
                                icon: "viewfinder",
                                tint: .blue,
                                title: "焦点导航中",
                                detail: server.focusNavCurrentTitle ?? server.frontmostAppName,
                                stopTitle: "停止",
                                stopAccessibilityLabel: "停止焦点导航",
                                onStop: { server.stopFocusNavigation() }
                            )
                        }

                        if let reminder = server.bluetoothReminder, reminder.approved {
                            activeModeRow(
                                icon: "bell.badge.fill",
                                tint: .teal,
                                title: "后台智能提醒",
                                detail: reminder.status,
                                stopTitle: "关闭",
                                stopAccessibilityLabel: "关闭后台智能提醒",
                                onStop: { server.stopReminder() }
                            )
                        }
                    }
                }
            }
            .padding(12)
            .background(alignment: .leading) {
                if !reduceTransparency && (server.isRunning || isConnected) {
                    RadialGradient(
                        colors: [
                            YunPadTheme.brandSky.opacity(colorScheme == .dark ? 0.20 : 0.16),
                            YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.08 : 0.05),
                            .clear
                        ],
                        center: .init(x: 0.14, y: 0.45),
                        startRadius: 8,
                        endRadius: 150
                    )
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: YunPadTheme.heroCornerRadius, style: .continuous))
        }
    }

    private var headlineText: String {
        if let name = server.connectedDeviceName {
            return YunPadFormatters.sanitizedDeviceName(name, maxLength: 28)
        }
        if hasServiceError {
            return "服务启动异常"
        }
        if server.isRunning {
            return "等待 iPhone 连接"
        }
        return "正在启动局域网服务…"
    }

    @ViewBuilder
    private var statusSubtitle: some View {
        if isConnected {
            HStack(spacing: 6) {
                statusDot(color: .green)
                Text("已连接")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if let label = server.linkInfo?.medium.shortLabel {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                if server.isControlChannelEncrypted {
                    Label("已加密", systemImage: "lock.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                } else {
                    Label("未加密", systemImage: "lock.open")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .labelStyle(.titleAndIcon)
                }
            }
        } else if hasServiceError {
            HStack(spacing: 5) {
                statusDot(color: .orange)
                Text("请展开「服务详情」查看")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        } else if server.isRunning {
            HStack(spacing: 5) {
                statusDot(color: .green)
                Text("在 iPhone 上打开云板即可配对")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            HStack(spacing: 5) {
                statusDot(color: .orange)
                Text("正在注册 Bonjour 服务…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var foregroundTargetRow: some View {
        HStack(spacing: 8) {
            if let icon = server.frontmostAppIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "macwindow")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            }

            Text("控制目标")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(server.frontmostAppName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
    }

    private var hasActiveSubModes: Bool {
        server.isLiveViewActive || server.isFocusNavActive || (server.bluetoothReminder?.approved == true)
    }

    private func activeModeRow(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        stopTitle: String,
        stopAccessibilityLabel: String,
        onStop: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(stopTitle, role: .destructive) {
                onStop()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityLabel(stopAccessibilityLabel)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(tint.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statusDot(color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
    }
}
