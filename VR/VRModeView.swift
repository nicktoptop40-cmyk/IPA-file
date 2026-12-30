import SwiftUI

struct VRModeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store

    var body: some View {
        SectionScreen(title: "Modo VR", subtitle: "Para headsets VR Box com lentes ajustáveis") {
            VStack(alignment: .leading, spacing: 16) {
                Text("Central VR").font(NeonTheme.display(.title3))
                Text("Abra, encaixe o iPhone deitado no headset e escolha com o olhar. Para sair, olhe para baixo, em SAIR.")
                    .font(.subheadline)
                    .foregroundStyle(NeonTheme.inkSoft)
                HStack(spacing: 10) {
                    PrimaryButton(title: "Entrar em VR", symbolName: "view.3d") {
                        router.launch(.home, stereo: true)
                    }
                    SecondaryButton(title: "Ver na tela", symbolName: "iphone") {
                        router.launch(.home, stereo: false)
                    }
                }
            }
            .panelPadding()

            VStack(alignment: .leading, spacing: 16) {
                Text("Lentes").font(.headline)
                Text("Separação \(ValueFormat.millimeters(store.settings.lens.separation)), campo de visão \(ValueFormat.degrees(store.settings.lens.fieldOfView))")
                    .font(.subheadline)
                    .foregroundStyle(NeonTheme.inkSoft)
                SecondaryButton(title: "Calibrar lentes", symbolName: "circle.grid.cross") {
                    router.launch(.lens, stereo: true)
                }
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

    private var motionNote: String {
        services.capabilities.supports3DOF
            ? "Olhe para a frente ao entrar: essa direção vira o centro."
            : "Este aparelho não tem sensores de movimento. Arraste o dedo para olhar em volta."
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
