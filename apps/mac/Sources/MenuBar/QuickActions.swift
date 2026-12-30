import PadHostCore
import SwiftUI

/// Equal-width actions for microphone setup and phone approval.
struct QuickActions: View {
    let server: PadLANServer

    private var isConnected: Bool {
        server.connectedDeviceName != nil
    }

    private var isApprovalPending: Bool {
        server.pendingApprovalRequestID != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PadGlassGroup {
                HStack(spacing: 8) {
                    microphoneButton
                    phoneApprovalButton
                }
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
            }

            if server.configuringMicrophone {
                HStack(spacing: 4) {
                    Label("请在\(server.voice.method.name)选择云板麦克风", systemImage: "waveform")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    PadInfoTip(title: "配置 iPhone 麦克风") {
                        Text("在输入法的「语音输入」设置中选择「云板 iPhone 麦克风」。")
                        Text("设备保留两分钟，配置期间只提供静音。选好后点「结束配置」。")
                        Text("如无法收音，请检查输入法的「仅系统录音」权限。")
                    }
                }
                .padding(.horizontal, 4)
            }

            if let error = server.microphoneSetupError {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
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

    private var microphoneButton: some View {
        Button {
            if server.configuringMicrophone {
                server.cancelMicrophoneSetup()
            } else {
                server.prepareMicrophoneSetup()
            }
        } label: {
            Label(server.configuringMicrophone ? "结束配置" : "iPhone 麦",
                  systemImage: server.configuringMicrophone ? "stop.circle" : "mic")
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .padActionStyle(prominent: server.configuringMicrophone)
        .help(server.configuringMicrophone ? "结束配置" : "配置 iPhone 麦克风")
        .accessibilityLabel(server.configuringMicrophone ? "结束配置 iPhone 麦克风" : "配置 iPhone 麦克风")
    }

    private var phoneApprovalButton: some View {
        Button {
            _ = server.requestClientApproval(
                title: "确认敏感操作",
                detail: "来自 Mac 云板的面容/触控安全验证请求",
                requireBiometric: true
            )
        } label: {
            Label {
                Text(isApprovalPending ? "等待验证" : "手机验证")
            } icon: {
                if isApprovalPending {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "faceid")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24)
        }
        .padActionStyle()
        .disabled(!isConnected || isApprovalPending)
        .help(isConnected ? "推送面容或触控安全验证到已连接的 iPhone" : "连接 iPhone 后可推送安全验证")
        .accessibilityLabel("推送验证到 iPhone")
    }
}
