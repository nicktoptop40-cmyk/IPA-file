import SwiftUI

struct LibraryView: View {
    var body: some View {
        SectionScreen(title: "Aplicativos", subtitle: "O iOS não permite listar todos os apps instalados") {
            UpcomingPanel(stage: 5, features: [
                "Atalhos para apps com URL Scheme conhecido",
                "Pesquisa, categorias e favoritos",
                "Histórico de abertura"
            ])
        }
    }
}
