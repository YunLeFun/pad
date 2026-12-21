import AppKit
import SwiftUI

/// Brand palette, adaptive surfaces, and text formatting helpers for YunPadMac.
enum YunPadTheme {
    /// Brand sky cyan (#27BEFF) from AppIcon.icon.
    static let brandSky = Color(.sRGB, red: 0.15294, green: 0.74510, blue: 1.0, opacity: 1.0)
    /// Brand cobalt blue (#185EF0) from AppIcon.icon.
    static let brandCobalt = Color(.sRGB, red: 0.09412, green: 0.36863, blue: 0.94118, opacity: 1.0)

    static let brandGradient = LinearGradient(
        colors: [brandSky, brandCobalt],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let popoverWidth: CGFloat = 344
    static let popoverPadding: CGFloat = 14
    static let sectionSpacing: CGFloat = 12
    static let heroCornerRadius: CGFloat = 16
    static let tileCornerRadius: CGFloat = 12
    static let approvalPanelWidth: CGFloat = 368
}

/// Safe formatting and sanitization helpers for user-facing display strings.
enum YunPadFormatters {
    /// Formats a 6-digit verification code as "XXX XXX" for faster visual comparison.
    static func formattedShortCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count == 6 else { return trimmed }
        let mid = compact.index(compact.startIndex, offsetBy: 3)
        return "\(compact[..<mid]) \(compact[mid...])"
    }

    /// Strips control characters and directional overrides from peer-supplied device names.
    static func sanitizedDeviceName(_ raw: String, maxLength: Int = 40) -> String {
        let forbidden: Set<UInt32> = [
            0x202A, 0x202B, 0x202C, 0x202D, 0x202E, // bidi embedding/override
            0x2066, 0x2067, 0x2068, 0x2069,         // bidi isolate
            0x200E, 0x200F, 0x061C, 0xFEFF          // marks / BOM
        ]
        let cleanedScalars = raw.unicodeScalars.filter { scalar in
            if CharacterSet.controlCharacters.contains(scalar) { return false }
            if forbidden.contains(scalar.value) { return false }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "未知设备" }
        if cleaned.count > maxLength {
            return String(cleaned.prefix(maxLength - 1)) + "…"
        }
        return cleaned
    }
}

/// Native grouped fill container sitting cleanly inside the system MenuBarExtra Liquid Glass popover.
struct ConnectionSurface<Content: View>: View {
    var cornerRadius: CGFloat = YunPadTheme.heroCornerRadius
    var tint: Color? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .background {
                if reduceTransparency {
                    shape.fill(colorScheme == .dark ? Color(nsColor: .controlBackgroundColor) : Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045))
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.08))
                            }
                        }
                }
            }
            .overlay {
                if reduceTransparency {
                    shape.strokeBorder(
                        (tint ?? Color.primary).opacity(colorScheme == .dark ? 0.22 : 0.14),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
            }
    }
}

/// Grouped tile surface sitting cleanly on the native MenuBarExtra glass without glass-on-glass stacking.
struct QuickTileSurface: ViewModifier {
    var cornerRadius: CGFloat = YunPadTheme.tileCornerRadius
    var isActive: Bool = false
    var tint: Color = YunPadTheme.brandCobalt
    var interactive: Bool = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if isActive {
                    shape.fill(tint.opacity(colorScheme == .dark ? (isHovered && interactive ? 0.26 : 0.20) : (isHovered && interactive ? 0.20 : 0.16)))
                } else if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    let baseOpacity = colorScheme == .dark ? 0.075 : 0.055
                    let hoverBoost = (interactive && isHovered) ? 0.04 : 0.0
                    shape.fill(Color.primary.opacity(baseOpacity + hoverBoost))
                }
            }
            .overlay {
                if reduceTransparency || isActive {
                    shape.strokeBorder(
                        isActive ? tint.opacity(colorScheme == .dark ? 0.48 : 0.36) : Color.primary.opacity(0.14),
                        lineWidth: isActive ? 0.9 : 0.65
                    )
                    .allowsHitTesting(false)
                }
            }
            .onHover { hovering in
                guard interactive else { return }
                isHovered = hovering
            }
    }
}

/// Native macOS 26 Liquid Glass surface for standalone floating panels (without redundant manual shadow).
struct FloatingGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive: Bool = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(macOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background {
                    if reduceTransparency {
                        shape.fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        shape.fill(.regularMaterial)
                    }
                }
                .overlay {
                    shape.strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.12),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.18), radius: 10, y: 4)
        }
    }
}

/// Clean borderless toolbar button designed to sit inside a Liquid Glass capsule bar (zero glass-on-glass).
struct FloatingGlassToolbarButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color = YunPadTheme.brandCobalt
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if prominent {
                    Capsule(style: .continuous)
                        .fill(tint.opacity(configuration.isPressed ? 0.80 : (isHovered ? 0.95 : 0.90)))
                } else if configuration.isPressed || isHovered {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? (colorScheme == .dark ? 0.20 : 0.14) : (colorScheme == .dark ? 0.13 : 0.08)))
                }
            }
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func quickTileSurface(
        cornerRadius: CGFloat = YunPadTheme.tileCornerRadius,
        isActive: Bool = false,
        tint: Color = YunPadTheme.brandCobalt,
        interactive: Bool = true
    ) -> some View {
        modifier(QuickTileSurface(
            cornerRadius: cornerRadius,
            isActive: isActive,
            tint: tint,
            interactive: interactive
        ))
    }

    /// Standard prominent button style matching macOS 26 utility panels without conflicting floating glass chrome.
    func approvalPrimaryButtonStyle() -> some View {
        buttonStyle(.borderedProminent)
    }

    func floatingGlassSurface<S: InsettableShape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(FloatingGlassSurface(shape: shape, interactive: interactive))
    }

    /// Softly fades overflowing top/bottom edges of a vertical `ScrollView` and hides thick legacy scrollbars.
    func scrollEdgeFadeMask(top: CGFloat = 14, bottom: CGFloat = 20) -> some View {
        modifier(ScrollEdgeFadeModifier(topFade: top, bottomFade: bottom))
    }

    @ViewBuilder
    func floatingGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            glassEffectID(id, in: namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            self
        }
    }
}

/// Dynamic top/bottom alpha gradient fade mask for vertical `ScrollView`s.
private struct ScrollEdgeState: Equatable, Sendable {
    var canScrollUp = false
    var canScrollDown = false
}

struct ScrollEdgeFadeModifier: ViewModifier {
    var topFade: CGFloat = 14
    var bottomFade: CGFloat = 20

    @State private var edges = ScrollEdgeState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: ScrollEdgeState.self) { geo in
                    let overflow = geo.contentSize.height > geo.visibleRect.height + 2
                    return ScrollEdgeState(
                        canScrollUp: overflow && geo.visibleRect.minY > 2,
                        canScrollDown: overflow && geo.visibleRect.maxY < geo.contentSize.height - 2
                    )
                } action: { _, next in
                    if reduceMotion {
                        edges = next
                    } else {
                        withAnimation(.easeOut(duration: 0.14)) {
                            edges = next
                        }
                    }
                }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [edges.canScrollUp ? .clear : .black, .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: topFade)

                        Color.black

                        LinearGradient(
                            colors: [.black, edges.canScrollDown ? .clear : .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: bottomFade)
                    }
                }
        } else {
            content
                .scrollIndicators(.hidden)
        }
    }
}

/// Native-backed toggle style placing a mini switch in the top-right corner of a quick-action tile.
struct TileSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                configuration.isOn.toggle()
            } label: {
                configuration.label
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .padding([.top, .trailing], 9)
        }
        .contentShape(Rectangle())
    }
}
