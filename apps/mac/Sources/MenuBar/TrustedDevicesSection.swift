import PadHostCore
import PadProtocol
import SwiftUI

/// Collapsible list of trusted peer devices with connected-first ordering and inline revoke confirmation.
struct TrustedDevicesSection: View {
    let server: PadLANServer
    @State private var isExpanded = false
    @State private var pendingRevokeID: String?

    private var sortedDevices: [PadTrustedDevice] {
        let activeID = server.connectedClientID
        return server.trustedDevices.sorted { lhs, rhs in
            let lhsConnected = lhs.id == activeID
            let rhsConnected = rhs.id == activeID
            if lhsConnected != rhsConnected {
                return lhsConnected
            }
            return lhs.pairedAt > rhs.pairedAt
        }
    }

    var body: some View {
        if !server.trustedDevices.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                deviceList
                    .padding(.top, 6)
            } label: {
                HStack(spacing: 6) {
                    Text("已信任设备")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("\(server.trustedDevices.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                    Spacer(minLength: 0)
                }
            }
            .tint(.secondary)
        }
    }

    @ViewBuilder
    private var deviceList: some View {
        let content = VStack(spacing: 6) {
            ForEach(sortedDevices) { device in
                deviceRow(device)
            }
        }
        if sortedDevices.count > 3 {
            ScrollView {
                content
            }
            .scrollEdgeFadeMask(top: 10, bottom: 16)
            .frame(height: 168)
        } else {
            content
        }
    }

    private func deviceRow(_ device: PadTrustedDevice) -> some View {
        let isConnected = device.id == server.connectedClientID
        let code = YunPadFormatters.formattedShortCode(PadDeviceIdentity.shortCode(for: device.id))
        let displayName = YunPadFormatters.sanitizedDeviceName(device.name, maxLength: 26)
        let isConfirmingRevoke = pendingRevokeID == device.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isConnected ? "iphone.radiowaves.left.and.right" : "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isConnected ? YunPadTheme.brandCobalt : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        (isConnected ? YunPadTheme.brandCobalt : Color.secondary).opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if device.identityPublicKey != nil {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .help("已绑定加密设备身份")
                                .accessibilityLabel("已绑定加密身份")
                        }
                    }
                    HStack(spacing: 4) {
                        Text(code)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        if isConnected {
                            Text("· 当前已连接")
                                .font(.caption2)
                                .foregroundStyle(.green)
                        }
                    }
                }

                Spacer(minLength: 4)

                Menu {
                    Button(role: .destructive) {
                        pendingRevokeID = device.id
                    } label: {
                        Label("取消信任…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("\(displayName) 更多操作")
            }

            if isConfirmingRevoke {
                HStack(spacing: 6) {
                    Text(isConnected ? "取消后将断开当前连接" : "确定取消信任此设备？")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("保留") {
                        pendingRevokeID = nil
                    }
                    .controlSize(.mini)
                    Button("取消信任", role: .destructive) {
                        pendingRevokeID = nil
                        server.revokeTrustedDevice(id: device.id)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(isConnected ? 0.065 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
