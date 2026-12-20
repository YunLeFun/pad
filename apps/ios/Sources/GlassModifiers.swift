import SwiftUI

extension View {
    @ViewBuilder
    func glassGroup() -> some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 4) { self }
        } else {
            self
        }
    }

    @ViewBuilder
    func padButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    // Keep the exclusive tap/long-press gesture on the primary deck keys.
    @ViewBuilder
    func primaryKeySurface(tint: Color, cornerRadius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            background(tint, in: shape)
        }
    }

    func relayButton(prominent: Bool = false) -> some View {
        controlSize(.mini)
            .padButtonStyle(prominent: prominent)
            .buttonBorderShape(.circle)
            .frame(width: 44, height: 44)
    }

    @ViewBuilder
    func relayField() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func deckShape() -> some View {
        if #available(iOS 26.0, *) {
            buttonBorderShape(.roundedRectangle(radius: 18))
        } else {
            buttonBorderShape(.roundedRectangle(radius: 16))
        }
    }

    @ViewBuilder
    func capsuleSurface() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    @ViewBuilder
    func keySurface() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

extension View {
    @ViewBuilder
    func shortcutSurface(interactive: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.thinMaterial, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false))
        }
    }

    func panelCard() -> some View {
        background(Color(.secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    func actionIcon(_ color: Color = .blue) -> some View {
        font(.system(size: 17, weight: .medium))
            .frame(width: 32, height: 32)
            .modifier(ActionTint(color: color, boxed: true))
            .accessibilityHidden(true)
    }

    func actionTint(_ color: Color) -> some View {
        modifier(ActionTint(color: color, boxed: false))
    }
}

enum ActionPalette: String, CaseIterable {
    case colorful, monochrome, minimal
    static let storageKey = "yunpad.actionPalette"

    var title: String {
        switch self {
        case .colorful: "多彩"
        case .monochrome: "单色"
        case .minimal: "极简"
        }
    }

    func resolve(_ color: Color) -> Color {
        switch self {
        case .colorful: color
        case .monochrome: .accentColor
        case .minimal: .primary
        }
    }
}

private struct ActionTint: ViewModifier {
    @AppStorage(ActionPalette.storageKey) private var palette = ActionPalette.colorful
    let color: Color
    let boxed: Bool

    func body(content: Content) -> some View {
        let tint = palette.resolve(color)
        content.foregroundStyle(tint)
            .background {
                if boxed {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(palette == .minimal ? 0.06 : 0.12))
                }
            }
    }
}

struct ActionPaletteSettings: View {
    @AppStorage(ActionPalette.storageKey) private var palette = ActionPalette.colorful

    var body: some View {
        Section {
            Picker("按钮配色", selection: $palette) {
                ForEach(ActionPalette.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("yunpad.settings.actionPalette")
            HStack {
                Image(systemName: "play.display").actionIcon(.purple)
                Image(systemName: "doc.on.doc").actionIcon(.teal)
                Image(systemName: "speaker.wave.2.fill").actionIcon(.blue)
                Image(systemName: "hand.tap").actionIcon(.orange)
                Image(systemName: "xmark.square").actionIcon(.red)
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        } header: {
            Text("按钮配色")
        } footer: {
            Text("多彩按功能区分图标，单色跟随主题色，极简使用黑白灰。")
        }
    }
}

struct PhoneMicrophoneIcon: View {
    let recording: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func tint(recording: Bool) -> Color {
        recording ? .red : .green.opacity(0.20)
    }

    var body: some View {
        Image(systemName: recording ? "waveform" : "mic.fill")
            .foregroundStyle(recording ? Color.white : (scheme == .dark ? Color.green : Color(red: 0.02, green: 0.45, blue: 0.21)))
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: recording && !reduceMotion)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}
