import SwiftUI

/// Permission status UI: prominent card when Accessibility is missing, quiet single row when all granted.
struct PermissionStrip: View {
    let permissions: PermissionMonitor

    var body: some View {
        if !permissions.accessibilityGranted {
            accessibilityWarningCard
        } else if permissions.allGranted {
            allGrantedQuietRow
        } else {
            screenCaptureOptionalRow
        }
    }

    private var accessibilityWarningCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("需要「辅助功能」权限")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("开启后 iPhone 才能注入键盘、触控与快捷键")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("去授权") {
                    permissions.requestAccessibility()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }

            if !permissions.screenCaptureGranted {
                Divider().opacity(0.45)
                HStack(spacing: 6) {
                    Image(systemName: "circle.dashed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("屏幕录制未开启（用于随身看屏与截屏）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("开启") {
                        permissions.requestScreenCapture()
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    private var allGrantedQuietRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("辅助功能与屏幕录制已就绪")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 24)
    }

    private var screenCaptureOptionalRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.dashed")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("屏幕录制未开启")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text("可选，用于随身看屏、放大精裁与文字识别")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("开启") {
                permissions.requestScreenCapture()
            }
            .controlSize(.mini)
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
    }
}
