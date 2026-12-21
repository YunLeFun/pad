import PadProtocol
import SwiftUI

extension PadActionColorToken {
    /// Resolves a cross-platform semantic color token to its macOS SwiftUI color.
    var swiftUIColor: Color {
        switch self {
        case .blue: .blue
        case .teal: .teal
        case .indigo: .indigo
        case .orange: .orange
        case .red: .red
        case .green: .green
        case .pink: .pink
        case .purple: .purple
        case .gray: .gray
        case .accent: .accentColor
        case .primary: .primary
        case .hex(let rgb):
            Color(
                .sRGB,
                red: Double(rgb >> 16) / 255.0,
                green: Double((rgb >> 8) & 255) / 255.0,
                blue: Double(rgb & 255) / 255.0
            )
        }
    }
}

/// Applies the user's active `PadActionPalette` (`多彩` / `单色` / `极简`) live to any icon or legend.
struct PadActionTintModifier: ViewModifier {
    @AppStorage(PadActionPalette.storageKey) private var paletteRaw = PadActionPalette.colorful.rawValue
    let token: PadActionColorToken

    private var palette: PadActionPalette {
        PadActionPalette(rawValue: paletteRaw) ?? .colorful
    }

    func body(content: Content) -> some View {
        content.foregroundStyle(token.resolved(for: palette).swiftUIColor)
    }
}

extension View {
    func padActionTint(_ token: PadActionColorToken) -> some View {
        modifier(PadActionTintModifier(token: token))
    }
}

/// Semantic visual role for unified YunPad macOS buttons.
enum PadKeyRole {
    case key
    case heroAccent
    case heroPrimary
    case destructiveArmed
}

/// Shared tactile keycap surface used by both `PadKeyButtonStyle` and custom-gesture keys
/// (such as repeatable Backspace) so every key renders identically with zero compositor artifacts.
struct PadKeySurfaceBackground: View {
    var role: PadKeyRole = .key
    var cornerRadius: CGFloat = 12
    var isPressed: Bool = false
    var isHovered: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            fillLayer(shape: shape)
            if showsBorder {
                shape.strokeBorder(borderColor, lineWidth: borderWidth)
            }
            if role == .heroPrimary {
                // Subtle top inner rim to give the brand gradient key crisp depth on dark trays.
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func fillLayer(shape: RoundedRectangle) -> some View {
        switch role {
        case .heroPrimary:
            shape
                .fill(YunPadTheme.brandGradient)
                .brightness(isPressed ? -0.09 : (isHovered ? 0.05 : 0))
        case .destructiveArmed:
            shape.fill(Color.red.opacity(isPressed ? 0.82 : (isHovered ? 0.98 : 0.94)))
        case .heroAccent:
            shape.fill(
                YunPadTheme.brandCobalt.opacity(
                    colorScheme == .dark
                        ? (isPressed ? 0.36 : (isHovered ? 0.30 : 0.24))
                        : (isPressed ? 0.24 : (isHovered ? 0.19 : 0.14))
                )
            )
        case .key:
            if reduceTransparency {
                shape.fill(Color(nsColor: isPressed ? .selectedControlColor : .controlBackgroundColor))
            } else if colorScheme == .dark {
                shape.fill(Color.white.opacity(isPressed ? 0.19 : (isHovered ? 0.14 : 0.085)))
            } else {
                shape.fill(Color.black.opacity(isPressed ? 0.15 : (isHovered ? 0.10 : 0.055)))
            }
        }
    }

    private var showsBorder: Bool {
        switch role {
        case .heroPrimary, .destructiveArmed:
            false
        case .heroAccent, .key:
            true
        }
    }

    private var borderWidth: CGFloat {
        switch role {
        case .heroAccent:
            0.8
        case .key:
            reduceTransparency ? 0.85 : 0.65
        case .heroPrimary, .destructiveArmed:
            0
        }
    }

    private var borderColor: Color {
        switch role {
        case .heroAccent:
            YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.38 : 0.26)
        case .key:
            if reduceTransparency {
                Color.primary.opacity(0.22)
            } else if colorScheme == .dark {
                Color.white.opacity(isHovered ? 0.16 : 0.10)
            } else {
                Color.black.opacity(isHovered ? 0.14 : 0.08)
            }
        case .heroPrimary, .destructiveArmed:
            .clear
        }
    }
}

/// Unified tactile keycap style shared by Menu Bar quick triggers and Floating Pad.
/// Uses explicit saturated fills so prominent keys stay vivid inside non-activating `NSPanel`s.
struct PadKeyButtonStyle: ButtonStyle {
    var role: PadKeyRole = .key
    var cornerRadius: CGFloat = 10
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .foregroundStyle(foregroundColor)
            .background {
                PadKeySurfaceBackground(
                    role: role,
                    cornerRadius: cornerRadius,
                    isPressed: configuration.isPressed,
                    isHovered: isHovered
                )
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        switch role {
        case .heroPrimary, .destructiveArmed:
            .white
        case .heroAccent, .key:
            .primary
        }
    }
}

/// Frosted outer tray for the expanded Floating Pad so dense background text never bleeds through key gaps.
struct FrostedFloatingTrayModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(
                                colorScheme == .dark
                                    ? Color.black.opacity(0.42)
                                    : Color.white.opacity(0.58)
                            )
                        }
                }
            }
            .overlay {
                shape.strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.14)
                        : Color.black.opacity(0.10),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.18),
                radius: 11,
                y: 5
            )
    }
}

extension View {
    func frostedFloatingTray(cornerRadius: CGFloat = 24) -> some View {
        modifier(FrostedFloatingTrayModifier(cornerRadius: cornerRadius))
    }
}

/// Proportional span row matching iOS `PanelRow` so 2-span Hero keys align identically on macOS.
struct PadPanelRow: Layout {
    let spans: [Int]
    let height: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 320, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let totalSpans = max(1, spans.reduce(0, +))
        let unit = (bounds.width + spacing) / CGFloat(totalSpans)
        var x = bounds.minX
        for (view, span) in zip(subviews, spans) {
            let width = max(0, unit * CGFloat(span) - spacing)
            view.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
            x += width + spacing
        }
    }
}
