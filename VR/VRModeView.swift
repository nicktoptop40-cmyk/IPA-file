import SwiftUI

struct VRModeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store

    var body: some View {
        SectionScreen(title: "Modo VR", subtitle: "Escolha o headset e encaixe o iPhone deitado") {
            VStack(spacing: 10) {
                ForEach(HeadsetModel.allCases) { model in
                    HeadsetRow(model: model, isSelected: store.settings.headset == model) { select(model) }
                }
            }
            .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 14) {
                PrimaryButton(title: "Entrar em VR", symbolName: "eyeglasses") { router.launch(.apps, stereo: true) }
                HStack(spacing: 10) {
                    SecondaryButton(title: "Central", symbolName: "circle.hexagongrid") { router.launch(.home, stereo: true) }
                    SecondaryButton(title: "Calibrar", symbolName: "circle.grid.cross") { router.launch(.lens, stereo: true) }
                }
                Text(store.settings.headset.cameraNote)
                    .font(.footnote)
                    .foregroundStyle(NeonTheme.inkSoft)
            }
            .panelPadding()

            VStack(alignment: .leading, spacing: 14) {
                Text("Gestos").font(.headline)
                gesture("hand.point.up.left", "Apontar", "Estique o indicador: um laser sai da mão e mostra o alvo.")
                gesture("hand.pinch", "Pinça", "Junte polegar e indicador para clicar.")
                gesture("hand.draw", "Pinça e arraste", "Segure a moldura para mover a janela, ou a página para rolar.")
                gesture("hand.raised.fill", "Mão aberta", "Deixe a mão aberta e parada por um instante para abrir o menu.")
                gesture("arrow.up.left.and.arrow.down.right", "Duas pinças", "Afaste as mãos segurando a moldura para aumentar.")
                gesture("hand.raised.fingers.spread.fill", "Punho fechado", "Pega a janela por qualquer ponto. Puxe ou empurre para mudar a distância.")
                gesture("arrow.left.and.right", "Passada de mão", "Mova a mão para o lado para trocar a página do menu.")
            }
            .panelPadding()

            VStack(alignment: .leading, spacing: 12) {
                Text("Antes de começar").font(.headline)
                Label(motionNote, systemImage: "gyroscope")
                Label("Use sentado ou em um espaço livre.", systemImage: "figure.seated.side")
                Label("Pare se sentir enjoo ou cansaço nos olhos.", systemImage: "eye")
            }
            .font(.subheadline)
            .panelPadding()
        }
    }

    private func select(_ model: HeadsetModel) {
        store.settings.headset = model
        if let lens = model.lens { store.settings.lens = lens }
    }

    private func gesture(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(NeonTheme.hologram)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(NeonTheme.inkSoft)
            }
        }
    }

    private var motionNote: String {
        services.capabilities.supports3DOF
            ? "Olhe para a frente ao entrar: essa direção vira o centro."
            : "Este aparelho não tem sensores de movimento. Arraste o dedo para olhar em volta."
    }
}

private struct HeadsetRow: View {
    let model: HeadsetModel
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? NeonTheme.cyan : NeonTheme.inkSoft)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.name).font(.headline)
                    Text(model.measures)
                        .font(.footnote)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : NeonTheme.inkSoft)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.white : NeonTheme.ink)
            .padding(16)
            .background {
                if isSelected { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(NeonTheme.ink) }
            }
            .glassPanel(radius: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// Painel de vidro com o espaçamento padrão das telas.
    func panelPadding() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel()
            .padding(.horizontal, 20)
    }
}
