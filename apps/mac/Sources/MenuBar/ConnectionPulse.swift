import SwiftUI

/// 52×52 brand focal badge showing live discovery pulse when waiting or an iPhone badge when connected.
struct ConnectionPulse: View {
    let isRunning: Bool
    let isConnected: Bool
    let isError: Bool
    let isPopoverVisible: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulseActive = false

    private var shouldAnimatePulse: Bool {
        isPopoverVisible && isRunning && !isConnected && !isError && !reduceMotion
    }

    var body: some View {
        ZStack {
            if isRunning && !isConnected && !isError {
                Circle()
                    .stroke(YunPadTheme.brandSky.opacity(colorScheme == .dark ? 0.34 : 0.42), lineWidth: 1.4)
                    .frame(width: 48, height: 48)
                    .scaleEffect(pulseActive ? 1.18 : 0.86)
                    .opacity(pulseActive ? 0.0 : 0.7)
                    .animation(
                        shouldAnimatePulse
                            ? .easeOut(duration: 3.6).repeatForever(autoreverses: false)
                            : nil,
                        value: pulseActive
                    )
            }

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(backgroundStyle)
                .frame(width: 44, height: 44)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.75)
                }

            if isConnected {
                connectedGlyph
            } else if isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
            } else {
                VoiceWaveMark(isDimmed: !isRunning)
            }
        }
        .frame(width: 52, height: 52)
        .task(id: shouldAnimatePulse) {
            if shouldAnimatePulse {
                pulseActive = false
                await Task.yield()
                pulseActive = true
            } else {
                pulseActive = false
            }
        }
        .accessibilityHidden(true)
    }

    private var backgroundStyle: AnyShapeStyle {
        if isConnected {
            AnyShapeStyle(YunPadTheme.brandGradient)
        } else if isError {
            AnyShapeStyle(Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.14))
        } else if isRunning {
            AnyShapeStyle(YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.24 : 0.12))
        } else {
            AnyShapeStyle(Color.secondary.opacity(0.12))
        }
    }

    private var borderColor: Color {
        if isConnected {
            Color.white.opacity(0.28)
        } else if isError {
            Color.orange.opacity(0.45)
        } else if isRunning {
            YunPadTheme.brandSky.opacity(colorScheme == .dark ? 0.35 : 0.30)
        } else {
            Color.primary.opacity(0.08)
        }
    }

    private var connectedGlyph: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "iphone")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
            Circle()
                .fill(Color.green)
                .frame(width: 13, height: 13)
                .overlay {
                    Circle().strokeBorder(Color.white, lineWidth: 1.5)
                }
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                }
                .offset(x: 4, y: 3)
        }
    }
}

/// Five symmetrical rounded vertical bars mirroring AppIcon.icon's VoiceWave asset.
private struct VoiceWaveMark: View {
    let isDimmed: Bool
    private let barHeights: [CGFloat] = [7, 13, 20, 13, 7]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(Array(barHeights.enumerated()), id: \.offset) { _, height in
                Capsule(style: .continuous)
                    .fill(isDimmed ? AnyShapeStyle(Color.secondary.opacity(0.5)) : AnyShapeStyle(YunPadTheme.brandGradient))
                    .frame(width: 3, height: height)
            }
        }
    }
}
