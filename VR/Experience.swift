import SceneKit

enum ExperienceKind: String, CaseIterable, Identifiable {
    case home, apps, runner, space, arena, cinema, lens

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Central VR"
        case .apps: "Apps no VR"
        case .runner: "Neon Runner"
        case .space: "Space Explorer"
        case .arena: "VR Arena"
        case .cinema: "Cinema"
        case .lens: "Calibração das lentes"
        }
    }

    var summary: String {
        switch self {
        case .home: "Painéis flutuantes e seleção pelo olhar"
        case .apps: "Sites em janelas que você move com a mão"
        case .runner: "Corrida infinita entre prédios neon"
        case .space: "Voe entre planetas e descubra todos"
        case .arena: "Teste orientação, calibração e botões"
        case .cinema: "Seus vídeos em uma tela gigante"
        case .lens: "Ajuste a imagem ao seu headset"
        }
    }

    var category: GameCategory? {
        switch self {
        case .runner: .action
        case .space: .exploration
        case .arena: .training
        case .cinema: .video
        case .home, .apps, .lens: nil
        }
    }

    var coverName: String { "cover_\(rawValue)" }

    @MainActor
    func make(_ context: ExperienceContext) -> Experience {
        switch self {
        case .home: VRHomeExperience(context: context)
        case .apps: AppsExperience(context: context)
        case .runner: RunnerExperience(context: context)
        case .space: SpaceExperience(context: context)
        case .arena: ArenaExperience(context: context)
        case .cinema: CinemaExperience(context: context)
        case .lens: LensExperience()
        }
    }
}

enum GameCategory: String, CaseIterable, Identifiable {
    case action, exploration, training, video

    var id: Self { self }

    var label: String {
        switch self {
        case .action: "Ação"
        case .exploration: "Exploração"
        case .training: "Treino"
        case .video: "Vídeo"
        }
    }
}

/// Serviços que uma experiência pode usar.
@MainActor
struct ExperienceContext {
    var services: AppServices
    var store: SettingsStore
    var library: LibraryStore
    /// Site aberto ao entrar em Apps no VR.
    var initialURL: URL?

    func play(_ effect: SoundEffect) {
        services.sound.play(effect, settings: store.settings)
    }
}

/// O que muda a cada quadro.
struct FrameContext {
    var elapsed: Float
    var pose = HeadPose()
    var input = ControllerInput()
    var previousInput = ControllerInput()
    /// Toque ou botão pressionado neste quadro, quando não ativou um alvo do olhar.
    var isSelected = false
    /// Dedo mantido na tela.
    var isHolding = false
    /// Passo lateral por deslize: -1, 0 ou 1.
    var swipe = 0
    var activatedTarget: String?
    var pointers: [Pointer] = []
}

@MainActor
protocol Experience: AnyObject {
    var scene: SCNScene { get }
    var rig: ViewerRig { get }
    var gazeTargets: [GazeTarget] { get }
    /// Outra experiência pedida de dentro desta.
    var nextKind: ExperienceKind? { get }
    func update(_ frame: FrameContext)
    func stop()
}

extension Experience {
    var gazeTargets: [GazeTarget] { [] }
    var nextKind: ExperienceKind? { nil }
    func stop() {}
}
