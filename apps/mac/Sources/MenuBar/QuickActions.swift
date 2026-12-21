import PadHostCore
import SwiftUI

/// Three equal-width quick-action tiles for iPhone microphone setup, LAN-only mode, and phone approval.
struct QuickActions: View {
    let server: PadLANServer
    @Binding var localNetworkOnly: Bool

    @State private var confirmNetworkRestart = false
    @State private var pendingLocalNetworkValue: Bool?

    private var isConnected: Bool {
        server.connectedDeviceName != nil
    }

    private var isApprovalPending: Bool {
        server.pendingApprovalRequestID != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                microphoneTile
                lanOnlyTile
                phoneApprovalTile
            }

            if server.configuringMicrophone {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(YunPadTheme.brandCobalt)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text("请在微信输入法「语音输入」选择「云板 iPhone 麦克风」。设备保留两分钟，期间不采集声音。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("结束") {
                        server.cancelMicrophoneSetup()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(YunPadTheme.brandCobalt.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let error = server.microphoneSetupError {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if confirmNetworkRestart, let nextValue = pendingLocalNetworkValue {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("切换将断开当前连接并重启服务")
                        .font(.caption2)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("取消") {
                        confirmNetworkRestart = false
                        pendingLocalNetworkValue = nil
                    }
                    .controlSize(.mini)
                    Button("切换") {
                        localNetworkOnly = nextValue
                        confirmNetworkRestart = false
                        pendingLocalNetworkValue = nil
                        restartServer()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let status = server.lastApprovalStatus {
                HStack(spacing: 5) {
                    Image(systemName: isApprovalPending ? "hourglass" : "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var microphoneTile: some View {
        Button {
            if server.configuringMicrophone {
                server.cancelMicrophoneSetup()
            } else {
                server.prepareMicrophoneSetup()
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: server.configuringMicrophone ? "waveform" : "mic")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(server.configuringMicrophone ? YunPadTheme.brandCobalt : .primary)
                    Spacer(minLength: 0)
                    if server.configuringMicrophone {
                        Text("配置中")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(YunPadTheme.brandCobalt)
                    }
                }
                Spacer(minLength: 0)
                Text("iPhone 麦")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .quickTileSurface(isActive: server.configuringMicrophone, tint: YunPadTheme.brandCobalt)
        .accessibilityLabel(server.configuringMicrophone ? "结束配置 iPhone 麦克风" : "配置 iPhone 麦克风")
    }

    private var lanOnlyTile: some View {
        let binding = Binding<Bool>(
            get: { localNetworkOnly },
            set: { newValue in
                guard newValue != localNetworkOnly else { return }
                if isConnected {
                    pendingLocalNetworkValue = newValue
                    confirmNetworkRestart = true
                } else {
                    localNetworkOnly = newValue
                    restartServer()
                }
            }
        )

        return Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "wifi")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(localNetworkOnly ? YunPadTheme.brandCobalt : .primary)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                Text("仅局域网")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .toggleStyle(TileSwitchToggleStyle())
        .accessibilityLabel("仅用局域网")
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
        .quickTileSurface(isActive: localNetworkOnly, tint: YunPadTheme.brandCobalt, interactive: false)
    }

    private var phoneApprovalTile: some View {
        Button {
            _ = server.requestClientApproval(
                title: "确认敏感操作",
                detail: "来自 Mac 云板的面容/触控安全验证请求",
                requireBiometric: true
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if isApprovalPending {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "faceid")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isConnected ? .primary : .tertiary)
                    }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                Text("手机验证")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isConnected ? .primary : .tertiary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isConnected || isApprovalPending)
        .quickTileSurface(isActive: isApprovalPending, tint: YunPadTheme.brandCobalt, interactive: isConnected)
        .help(isConnected ? "推送面容或触控安全验证到已连接的 iPhone" : "连接 iPhone 后可推送安全验证")
        .accessibilityLabel("推送验证到 iPhone")
    }

    private func restartServer() {
        server.stop {
            server.start()
        }
    }
}
