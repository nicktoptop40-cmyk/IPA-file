import SceneKit

enum ExperienceKind: String, CaseIterable, Identifiable {
    case home, apps, pc, cilla, gorilla, runner, space, arena, cinema, lens, hands

    var id: Self { self }

    var title: String {
        switch self {
        case .home: "Central VR"
        case .apps: "Apps no VR"
        case .pc: "Roblox VR"
        case .cilla: "Cilla"
        case .gorilla: "Apple Gorilla Z"
        case .runner: "Neon Runner"
        case .space: "Space Explorer"
        case .arena: "VR Arena"
        case .cinema: "Cinema"
        case .lens: "Calibração das lentes"
        case .hands: "Calibração das mãos"
        }
    }

    var summary: String {
        switch self {
        case .home: "Painéis flutuantes e seleção pelo olhar"
        case .apps: "Sites em janelas que você move com a mão"
        case .pc: "O SteamVR do seu PC dentro do headset"
        case .cilla: "Corra com os braços e fuja, online"
        case .gorilla: "Ande com os braços e fuja da lava"
        case .runner: "Corrida infinita entre prédios neon"
        case .space: "Voe entre planetas e descubra todos"
        case .arena: "Teste orientação, calibração e botões"
        case .cinema: "Seus vídeos em uma tela gigante"
        case .lens: "Ajuste a imagem ao seu headset"
        case .hands: "Meça sua mão aberta e sua pinça"
        }
    }

    var category: GameCategory? {
        switch self {
        case .cilla, .gorilla, .runner: .action
        case .space: .exploration
        case .arena: .training
        case .cinema: .video
        case .home, .apps, .pc, .lens, .hands: nil
        }
    }

    /// Jogos em que o corpo se move pedem posição, não só giro da cabeça.
    var prefersSixDOF: Bool { self == .gorilla || self == .cilla }

    /// Jogos da biblioteca. O Cilla só aparece quando os arquivos dele estão no app.
    static var games: [ExperienceKind] { allCases.filter { $0.category != nil && $0.isAvailable } }

    var isAvailable: Bool { self != .cilla || WebGameFiles.cilla != nil }

    /// Nos jogos a mão aberta faz parte da ação, então ela não abre o menu.
    var allowsPalmMenu: Bool { self == .home || self == .apps || self == .cinema }

    var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .apps: "macwindow"
        case .pc: "desktopcomputer"
        case .cilla: "hare.fill"
        case .gorilla: "figure.climbing"
        case .runner: "figure.run"
        case .space: "moon.stars.fill"
        case .arena: "scope"
        case .cinema: "film"
        case .lens: "circle.grid.cross"
        case .hands: "hand.raised.fill"
        }
    }

    var coverName: String { "cover_\(rawValue)" }

    @MainActor
    func make(_ context: ExperienceContext) -> Experience {
        switch self {
        case .home: VRHomeExperience(context: context)
        case .apps: AppsExperience(context: context)
        case .pc: PCExperience(context: context)
        case .cilla: WebGameExperience(context: context, title: title, folder: WebGameFiles.cilla)
        case .gorilla: GorillaExperience(context: context)
        case .runner: RunnerExperience(context: context)
        case .space: SpaceExperience(context: context)
        case .arena: ArenaExperience(context: context)
        case .cinema: CinemaExperience(context: context)
        case .lens: LensExperience()
        case .hands: HandCalibrationExperience(context: context)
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
    /// Site aberto em Apps no VR, ou jogo do Roblox aberto no PC.
    var initialURL: URL?
    /// Para onde a calibração das mãos segue ao terminar.
    var afterCalibration = ExperienceKind.home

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
    var hands = HandFrame()
    /// Imagem dividida para o headset.
    var isStereo = true
}

/// Onde fica o botão Sair no headset.
enum ExitPlacement {
    case floor, above
}

@MainActor
protocol Experience: AnyObject {
    var scene: SCNScene { get }
    var rig: ViewerRig { get }
    var gazeTargets: [GazeTarget] { get }
    /// Outra experiência pedida de dentro desta.
    var nextKind: ExperienceKind? { get }
    /// Falso quando a experiência desenha as próprias mãos.
    var showsControllers: Bool { get }
    var exitPlacement: ExitPlacement { get }
    /// Ambiente trocável. Nil quando a experiência tem cenário próprio.
    var stage: EnvironmentStage? { get }
    /// Verdadeiro quando outra imagem cobre a cena e esconde o botão Sair.
    var coversScene: Bool { get }
    func update(_ frame: FrameContext)
    func stop()
}

extension Experience {
    var gazeTargets: [GazeTarget] { [] }
    var nextKind: ExperienceKind? { nil }
    var showsControllers: Bool { true }
    var exitPlacement: ExitPlacement { .floor }
    var stage: EnvironmentStage? { nil }
    var coversScene: Bool { false }
    func stop() {}
}
