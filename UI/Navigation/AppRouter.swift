import Observation

enum AppSection: String, CaseIterable, Identifiable {
    case home, library, games, vr, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Início"
        case .library: "Aplicativos"
        case .games: "Jogos"
        case .vr: "Modo VR"
        case .settings: "Ajustes"
        }
    }

    var summary: String {
        switch self {
        case .home: "Painel principal"
        case .library: "Atalhos, favoritos e pesquisa"
        case .games: "Neon Runner, Space Explorer e VR Arena"
        case .vr: "Tela dividida para VR Box"
        case .settings: "Visual, desempenho e energia"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house"
        case .library: "square.grid.2x2"
        case .games: "gamecontroller"
        case .vr: "view.3d"
        case .settings: "slider.horizontal.3"
        }
    }
}

@MainActor
@Observable
final class AppRouter {
    private(set) var section: AppSection = .home

    func open(_ section: AppSection) {
        self.section = section
    }
}
