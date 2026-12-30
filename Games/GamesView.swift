import SwiftUI

struct GamesView: View {
    var body: some View {
        SectionScreen(title: "Jogos", subtitle: "Três experiências próprias do VR BOX OS") {
            UpcomingPanel(stage: 6, features: [
                "Neon Runner: corrida infinita com obstáculos",
                "Space Explorer: planetas e exploração livre",
                "VR Arena: calibração e teste dos controles"
            ])
        }
    }
}
