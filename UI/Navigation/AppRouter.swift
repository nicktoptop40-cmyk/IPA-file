import Foundation
import Observation

enum AppSection: String, CaseIterable, Identifiable {
    case home, library, games, vr, roblox, controllers, settings

    /// Áreas do dock. Roblox e controles abrem pelo Início.
    static let dock: [AppSection] = [.home, .library, .games, .vr, .settings]

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Início"
        case .library: "Apps"
        case .games: "Jogos"
        case .vr: "Modo VR"
        case .roblox: "Roblox"
        case .controllers: "Controles"
        case .settings: "Ajustes"
        }
    }

    var summary: String {
        switch self {
        case .home: "Painel principal"
        case .library: "Sites em janelas e atalhos"
        case .games: "Jogos em VR e cinema"
        case .vr: "Tela dividida para VR Box"
        case .roblox: "Entre direto nas experiências"
        case .controllers: "Modelos 3D e teste de botões"
        case .settings: "Rastreamento, tela e áudio"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house"
        case .library: "square.grid.2x2"
        case .games: "gamecontroller"
        case .vr: "eyeglasses"
        case .roblox: "cube.fill"
        case .controllers: "dpad"
        case .settings: "slider.horizontal.3"
        }
    }
}

struct ExperienceLaunch: Identifiable, Equatable {
    var kind: ExperienceKind
    var isStereo: Bool
    /// Site aberto ao entrar em Apps no VR.
    var url: URL?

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

    func launch(_ kind: ExperienceKind, stereo: Bool, url: URL? = nil) {
        launched = ExperienceLaunch(kind: kind, isStereo: stereo, url: url)
    }

    /// Botão de um app. O Roblox entra em tela cheia, e sem um PC configurado abre a área que o prepara.
    func openInVR(_ shortcut: AppShortcut, hasPC: Bool) {
        if let kind = shortcut.experience {
            if hasPC { launch(kind, stereo: true) } else { open(.roblox) }
        } else if let url = shortcut.webURL {
            launch(.apps, stereo: true, url: url)
        }
    }
}
