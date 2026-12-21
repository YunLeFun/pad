import SwiftUI

/// Shared layout container for YunPad's floating approval and permission panels.
struct ApprovalPanelLayout<Content: View, Footer: View>: View {
    let icon: String
    let iconTint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(iconTint.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(iconTint)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            content()

            HStack(spacing: 10) {
                footer()
            }
        }
        .padding(20)
        .frame(width: YunPadTheme.approvalPanelWidth)
    }
}

/// Prominent grouped 6-digit verification code badge ("XXX XXX").
struct VerificationCodeView: View {
    let code: String
    var tint: Color = YunPadTheme.brandCobalt

    private var formatted: String {
        YunPadFormatters.formattedShortCode(code)
    }

    var body: some View {
        HStack {
            Spacer()
            Text(formatted)
                .font(.system(size: 30, weight: .semibold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("验证码 \(formatted)")
            Spacer()
        }
    }
}
