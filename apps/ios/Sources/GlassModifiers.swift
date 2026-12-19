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

    func relayButton(prominent: Bool = false) -> some View {
        controlSize(.mini)
            .padButtonStyle(prominent: prominent)
            .buttonBorderShape(.circle)
            .frame(minWidth: 44, minHeight: 44)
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
