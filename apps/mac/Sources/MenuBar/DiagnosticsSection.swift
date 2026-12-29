import PadHostCore
import PadProtocol
import SwiftUI

/// Always-visible row of common local keycap triggers using the unified YunPad button style and palette.
struct QuickTriggerBar: View {
    let server: PadLANServer
    @AppStorage(MacVoiceTriggerShortcut.storageKey) private var voiceShortcutRaw = MacVoiceTriggerShortcut.f6.rawValue
    @State private var showVoiceGuide = false

    private var activeVoiceShortcut: MacVoiceTriggerShortcut {
        MacVoiceTriggerShortcut.resolve(voiceShortcutRaw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("常用快捷触发")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showVoiceGuide = true
                } label: {
                    Label("语音配置", systemImage: "questionmark.circle")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("查看微信输入法语音快捷键配置引导")
                .popover(isPresented: $showVoiceGuide, arrowEdge: .bottom) {
                    VoiceSetupGuidePopover(
                        onTestTrigger: {
                            sendFromPopover(activeVoiceShortcut.command)
                        },
                        onDismiss: {
                            showVoiceGuide = false
                        }
                    )
                }
            }

            HStack(spacing: 6) {
                keycapButton(title: "语音", icon: "mic.fill", keyLabel: activeVoiceShortcut.shortLabel, colorToken: .accent) {
                    sendFromPopover(activeVoiceShortcut.command)
                }
                .contextMenu {
                    Button {
                        showVoiceGuide = true
                    } label: {
                        Label("语音输入配置引导…", systemImage: "questionmark.circle")
                    }
                    Button {
                        WeTypeVoiceSupport.openWeTypeSettings()
                    } label: {
                        Label(
                            WeTypeVoiceSupport.hasInstalledWeType ? "打开微信输入法设置" : "打开键盘设置",
                            systemImage: "gearshape"
                        )
                    }
                    Divider()
                    Section("语音触发快捷键") {
                        let current = activeVoiceShortcut
                        ForEach(MacVoiceTriggerShortcut.allCases) { option in
                            Button {
                                voiceShortcutRaw = option.rawValue
                            } label: {
                                if option == current {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    }
                }
                keycapButton(title: "Fn", icon: "fn", keyLabel: nil, colorToken: .indigo) {
                    sendFromPopover(.modifierTap(keyCode: .secondaryFn))
                }
                .help("模拟单按 Fn，可能触发系统功能。微信输入法建议使用 F6。")
                keycapButton(title: "回车", icon: "return", keyLabel: nil, colorToken: .accent) {
                    sendFromPopover(.keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false))
                }
                keycapButton(title: "Tab", icon: "arrow.right.to.line", keyLabel: nil, colorToken: .indigo) {
                    sendFromPopover(.keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false))
                }
            }
        }
    }

    /// Closes the menu bar popover and returns focus to the target app before posting keystrokes.
    private func sendFromPopover(_ command: PadCommand) {
        NSApp.keyWindow?.orderOut(nil)
        _ = server.reactivateFrontmostTargetIfNeeded()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            server.triggerLocal(command)
        }
    }

    private func keycapButton(
        title: String,
        icon: String,
        keyLabel: String?,
        colorToken: PadActionColorToken,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .padActionTint(colorToken)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                if let keyLabel {
                    Text(keyLabel)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(.horizontal, 4)
        }
        .buttonStyle(PadKeyButtonStyle(role: .key, cornerRadius: 9))
    }
}

/// Collapsed-by-default diagnostics drawer containing server port, last command, and errors.
struct DiagnosticsSection: View {
    let server: PadLANServer
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 4) {
                detailRow(
                    label: "服务端口",
                    value: server.listeningPort.map { ":\($0)" } ?? "未监听",
                    monospaced: true
                )
                detailRow(
                    label: "当前通路",
                    value: server.connectedDeviceName != nil
                        ? (server.linkInfo?.medium.displayName ?? "本地网络")
                        : "未连接",
                    monospaced: false
                )
                if let interfaceName = server.linkInfo?.interfaceName, !interfaceName.isEmpty {
                    detailRow(
                        label: "网络接口",
                        value: interfaceName,
                        monospaced: true
                    )
                }
                if let remoteAddress = server.linkInfo?.remoteAddress, !remoteAddress.isEmpty {
                    detailRow(
                        label: "设备地址",
                        value: remoteAddress,
                        monospaced: true
                    )
                }
                detailRow(
                    label: "点对点发现",
                    value: server.isPeerToPeerAdvertising
                        ? "已开启（等待连接）"
                        : (server.connectedDeviceName != nil ? "已自动暂停（低抖动）" : "未启动"),
                    monospaced: false
                )
                detailRow(
                    label: "最近指令",
                    value: server.lastCommandSummary,
                    monospaced: false
                )
                if let error = server.lastError {
                    HStack(alignment: .top, spacing: 6) {
                        Text("最近错误")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .frame(width: 52, alignment: .leading)
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(4)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Text("服务详情")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if server.lastError != nil {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel("存在异常信息")
                }
                Spacer(minLength: 0)
            }
        }
        .tint(.secondary)
    }

    private func detailRow(label: String, value: String, monospaced: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(monospaced ? .caption2.monospacedDigit() : .caption2)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }
}
