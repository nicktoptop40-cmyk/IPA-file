import SwiftUI

struct ControllersView: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router

    var body: some View {
        SectionScreen(title: "Controles", subtitle: "Arraste os modelos para girar e teste os botões") {
            VStack(spacing: 12) {
                ControllerModelView(hub: services.controllers)
                    .frame(height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: NeonTheme.panelRadius, style: .continuous))
                    .accessibilityLabel("Modelos 3D dos controles esquerdo e direito")
                TouchControls(hub: services.controllers)
                    .padding([.horizontal, .bottom], 14)
            }
            .glassPanel()
            .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 14) {
                Text("Origem dos comandos").font(.headline)
                source("Modelos 3D", "Visuais. Ficam parados e só animam as peças.", isActive: true)
                source("Controle por toque", "Os botões acima e os que aparecem nos jogos.", isActive: true)
                source(
                    "Controle Bluetooth",
                    services.controllers.names.first ?? "Nenhum conectado. Pareie nos Ajustes do iPhone.",
                    isActive: !services.controllers.names.isEmpty
                )
                source(
                    "Rastreamento no espaço",
                    "Indisponível: o iPhone não recebe a posição dos controles Meta Quest 3S.",
                    isActive: false
                )
            }
            .panelPadding()

            SecondaryButton(title: "Testar na VR Arena", symbolName: "scope") {
                router.launch(.arena, stereo: false)
            }
            .padding(.horizontal, 20)
        }
    }

    private func source(_ title: String, _ detail: String, isActive: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(isActive ? NeonTheme.cyanDeep : NeonTheme.inkSoft)
                .accessibilityLabel(isActive ? "Ativo" : "Inativo")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(NeonTheme.inkSoft)
            }
        }
    }
}
