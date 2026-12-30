import Observation

enum AppSection: String, CaseIterable, Identifiable {
    case home, library, games, vr, controllers, settings

    /// Áreas do dock. Os controles abrem pelo Início e pelos Ajustes.
    static let dock: [AppSection] = [.home, .library, .games, .vr, .settings]

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Início"
        case .library: "Aplicativos"
        case .games: "Jogos"
        case .vr: "Modo VR"
        case .controllers: "Controles"
        case .settings: "Ajustes"
        }
    }

    var summary: String {
        switch self {
        case .home: "Painel principal"
        case .library: "Atalhos, favoritos e pesquisa"
        case .games: "Três jogos próprios e cinema"
        case .vr: "Tela dividida para VR Box"
        case .controllers: "Modelos 3D e teste de botões"
        case .settings: "Rastreamento, tela e áudio"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house"
        case .library: "square.grid.2x2"
        case .games: "gamecontroller"
        case .vr: "view.3d"
        case .controllers: "dpad"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct ExperienceLaunch: Identifiable, Equatable {
    var kind: ExperienceKind
    var isStereo: Bool

    var id: String { kind.rawValue }
}

@MainActor
@Observable
final class AppRouter {
    private(set) var section: AppSection = .home
    /// Experiência em tela cheia, quando há uma aberta.
    var launched: ExperienceLaunch?

    func open(_ section: AppSection) {
        self.section = section
    }

    func launch(_ kind: ExperienceKind, stereo: Bool) {
        launched = ExperienceLaunch(kind: kind, isStereo: stereo)
    }
}
