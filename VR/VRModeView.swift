import SwiftUI

struct VRModeView: View {
    var body: some View {
        SectionScreen(title: "Modo VR", subtitle: "Para headsets VR Box com lentes ajustáveis") {
            UpcomingPanel(stage: 4, features: [
                "Imagem separada para cada olho",
                "Distância entre lentes, escala e centralização",
                "Correção da distorção das lentes"
            ])
        }
    }
}
