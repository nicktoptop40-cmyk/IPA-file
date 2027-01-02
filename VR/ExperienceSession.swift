import ARKit
import Observation
import SceneKit
import UIKit

/// Conduz a experiência aberta: lê sensores, mãos e controles, resolve os ponteiros e atualiza a cena.
@MainActor
@Observable
final class ExperienceSession {
    private static let exitTarget = "sessao.sair"
    static let monoFieldOfView = 65.0

    private(set) var kind: ExperienceKind
    private(set) var framesPerSecond = 0
    private(set) var wantsToClose = false
    var isStereo: Bool

    @ObservationIgnored private(set) var experience: Experience
    @ObservationIgnored let context: ExperienceContext
    /// Dedo mantido por mais tempo na tela.
    @ObservationIgnored var isHolding = false
    /// Dedo encostado na tela, e sua posição de 0 a 1.
    @ObservationIgnored var isTouching = false
    @ObservationIgnored var touchPoint = SIMD2<Float>(0.5, 0.5)
    @ObservationIgnored var viewAspect: Float = 1

    /// Cena só com os controles, desenhada por cima das janelas de apps.
    @ObservationIgnored let handScene = SkyStyle.white.makeScene()
    @ObservationIgnored let handRig = ViewerRig(farPlane: 10)

    /// Modo de rastreamento em uso, que pode ser outro que não o dos ajustes.
    @ObservationIgnored private var activeTracking: TrackingMode?
    @ObservationIgnored private var hasTapped = false
    @ObservationIgnored private var pendingSwipe = 0
    @ObservationIgnored private var previousInput = ControllerInput()
    @ObservationIgnored private var selector = GazeSelector()
    @ObservationIgnored private let models = ControllerModels()
    @ObservationIgnored private let reticle = SCNNode()
    @ObservationIgnored private let exitPanel = TextPanel(width: 0.5, height: 0.2, fontSize: 110)
    @ObservationIgnored private let pinchTap = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private let selectTap = UIImpactFeedbackGenerator(style: .medium)
    @ObservationIgnored private var previousHands = HandFrame()
    @ObservationIgnored private var hadPassthrough = false
    @ObservationIgnored private var frameCount = 0
    @ObservationIgnored private var frameTime: Float = 0

    /// Abertura em andamento, por cima da experiência já carregada.
    @ObservationIgnored private(set) var intro: IntroSequence?

    init(kind: ExperienceKind, isStereo: Bool, context: ExperienceContext, showsIntro: Bool = false) {
        self.kind = kind
        self.isStereo = isStereo
        self.context = context
        experience = kind.make(context)
        handScene.background.contents = nil
        handScene.rootNode.addChildNode(handRig.body)
        buildReticle()
        exitPanel.show("SAIR")
        attachOverlays()
        if showsIntro {
            let sequence = IntroSequence()
            experience.rig.body.addChildNode(sequence.node)
            intro = sequence
        }
    }

    /// Janelas da área de trabalho. Elas só aparecem quando a abertura termina.
    var windows: WindowSystem? { intro == nil ? workspace : nil }
    private var workspace: WindowSystem? { (experience as? AppsExperience)?.windows }

    /// Enquanto a abertura toca, só a cabeça e o cenário se mexem. Um toque ou uma pinça a encurta.
    private func play(_ intro: IntroSequence, elapsed: Float, isSkipping: Bool) {
        if let sound = intro.update(elapsed: elapsed, isSkipping: isSkipping) { context.play(sound) }
        reticle.isHidden = true
        exitPanel.node.isHidden = true
        models.root.isHidden = true
        guard intro.isFinished else { return }
        intro.node.removeFromParentNode()
        self.intro = nil
    }

    func open(_ kind: ExperienceKind) {
        experience.stop()
        experience = kind.make(context)
        selector = GazeSelector()
        self.kind = kind
        attachOverlays()
        if kind.category != nil { context.library.recordGame(kind) }
        if let activeTracking, activeTracking != trackingSettings.trackingMode { startTracking() } else { updatePassthrough() }
    }

    /// Ajustes do usuário, com 6DOF nos jogos que pedem e quando o iPhone permite.
    private var trackingSettings: AppSettings {
        var settings = context.store.settings
        if kind.prefersSixDOF, ARWorldTrackingConfiguration.isSupported { settings.trackingMode = .sixDOF }
        // Fora da Central e dos Apps o cenário é do jogo: a câmera não precisa de alta resolução.
        if experience.stage == nil { settings.environment = .neonWhite }
        return settings
    }

    func startTracking() {
        let settings = trackingSettings
        activeTracking = settings.trackingMode
        hadPassthrough = settings.environment == .passthrough
        context.services.tracker.start(settings: settings)
        context.services.hands.start(settings: settings)
    }

    /// Entrar ou sair do mundo real troca a resolução da câmera.
    private func updatePassthrough() {
        let settings = trackingSettings
        guard activeTracking != nil, hadPassthrough != (settings.environment == .passthrough) else { return }
        hadPassthrough.toggle()
        context.services.hands.start(settings: settings)
    }

    /// Toque leve ao fechar a pinça e mais firme ao segurar com o punho.
    private func giveHaptics(_ hands: HandFrame, settings: AppSettings) {
        defer { previousHands = hands }
        guard settings.hapticsEnabled else { return }
        for hand in Hand.allCases {
            guard let now = hands[hand], let before = previousHands[hand] else { continue }
            if now.isPinching, !before.isPinching { pinchTap.impactOccurred(intensity: 0.7) }
            if now.isFist, !before.isFist { selectTap.impactOccurred(intensity: 0.6) }
            // Aquece o motor antes de a pinça fechar: sem isso o primeiro toque atrasa.
            if now.pinchStrength > 0.4, !now.isPinching { pinchTap.prepare() }
        }
    }

    func tap() { hasTapped = true }
    func swipe(_ direction: Int) { pendingSwipe = direction }

    func close() {
        experience.stop()
        context.services.hands.stop()
        context.services.tracker.stop()
        context.services.sound.stop()
        context.services.controllers.touch = ControllerInput()
        context.services.controllers.hands = ControllerInput()
    }

    func step(elapsed: Float, interface: UIInterfaceOrientation) {
        let settings = context.store.settings
        let services = context.services
        let rig = experience.rig
        rig.configure(lens: settings.lens, monoFieldOfView: Self.monoFieldOfView)
        let pose = services.tracker.update(elapsed: elapsed, interface: interface, settings: settings)
        rig.apply(pose)

        experience.stage?.apply(settings.environment)
        experience.stage?.advance(elapsed: elapsed)
        updatePassthrough()
        services.hands.apply(settings)
        var hands = services.hands.update(head: pose, arImage: services.tracker.cameraImage, interface: interface)
        #if DEBUG
        if LaunchOptions.showsDemoHands { hands = DemoHands.frame(head: pose) }
        #endif
        giveHaptics(hands, settings: settings)
        services.controllers.hands = hands.input
        let input = services.controllers.read()
        if input.left.menu && !previousInput.left.menu { services.tracker.recenter() }
        let isSelecting = hasTapped || (input.isSelecting && !previousInput.isSelecting)
        if let intro {
            play(intro, elapsed: elapsed, isSkipping: isSelecting)
            previousInput = input
            hasTapped = false
            pendingSwipe = 0
            countFrame(elapsed)
            return
        }

        let pointers = makePointers(hands: hands, head: pose, input: input)
        let activated = select(pointers: pointers, rig: rig, isSelecting: isSelecting, elapsed: elapsed, settings: settings)
        if activated != nil {
            context.play(.select)
            if settings.hapticsEnabled { selectTap.impactOccurred() }
        }

        experience.update(FrameContext(
            elapsed: elapsed, pose: pose, input: input, previousInput: previousInput,
            isSelected: isSelecting && activated == nil, isHolding: isHolding, swipe: pendingSwipe,
            activatedTarget: activated, pointers: pointers, hands: hands, isStereo: isStereo
        ))
        models.update(
            input, hands: hands, pointers: pointers.filter { $0.source != .gaze }, showsResting: kind == .arena,
            style: settings.handStyle, scale: Float(settings.handScale), elapsed: elapsed
        )
        models.root.isHidden = !experience.showsControllers
        placeExit()
        handRig.configure(lens: settings.lens, monoFieldOfView: Self.monoFieldOfView)
        handRig.body.simdTransform = rig.body.simdTransform
        handRig.apply(pose)
        updateReticle(hasHands: !hands.isEmpty)
        previousInput = input
        hasTapped = false
        pendingSwipe = 0
        countFrame(elapsed)

        if activated == Self.exitTarget || (experience as? AppsExperience)?.wantsToExit == true {
            wantsToClose = true
        } else if let next = experience.nextKind {
            open(next)
        } else if hands.opensMenu, kind.allowsPalmMenu, kind != .apps {
            // Nos Apps, a própria área de trabalho abre e fecha o launcher.
            context.play(.discover)
            open(.apps)
        }
    }

    // MARK: Ponteiros

    /// Mãos têm prioridade. Sem elas, vale o dedo na tela cheia ou o olhar no headset.
    private func makePointers(hands: HandFrame, head: HeadPose, input: ControllerInput) -> [Pointer] {
        let pad = context.services.controllers.pad
        let result = Hand.allCases.compactMap { hand in
            hands[hand].map { Pointer.hand(hand, $0, head: head).pressed(by: pad, isOnlyHand: hands[hand.other] == nil) }
        }
        guard result.isEmpty else { return result }
        if isStereo {
            return [Pointer(
                source: .gaze, origin: head.position, direction: head.orientation.act(SIMD3(0, 0, -1)),
                isDown: isTouching || input.isSelecting
            )]
        }
        guard isTouching || hasTapped else { return [] }
        let reach = tan(Float(Self.monoFieldOfView) * .pi / 360)
        let local = SIMD3((touchPoint.x * 2 - 1) * reach * viewAspect, (1 - touchPoint.y * 2) * reach, -1)
        return [Pointer(
            source: .touch, origin: head.position, direction: head.orientation.act(simd_normalize(local)), isDown: isTouching
        )]
    }

    private func select(
        pointers: [Pointer], rig: ViewerRig, isSelecting: Bool, elapsed: Float, settings: AppSettings
    ) -> String? {
        var targets = experience.gazeTargets
        // Na imagem do PC ou de um jogo web o botão Sair não aparece, então não pode ser acionado.
        if isStereo, !experience.coversScene {
            targets.append(GazeTarget(id: Self.exitTarget, position: exitPanel.node.simdWorldPosition, radius: 0.2))
        }
        var eye = rig.eyePosition
        var gaze = rig.gaze
        var dwell = Float(settings.gazeDwell)
        if let pointer = pointers.first(where: \.isDown) ?? pointers.first, pointer.source != .gaze {
            eye = rig.body.simdConvertPosition(pointer.origin, to: nil)
            gaze = simd_normalize(rig.body.simdConvertVector(pointer.direction, to: nil))
            // Com a mão, só a pinça escolhe.
            dwell = .infinity
        }
        return selector.update(
            targets: targets, eye: eye, gaze: gaze, isSelecting: isSelecting, elapsed: elapsed, dwell: dwell
        )
    }

    // MARK: Elementos fixos

    private func buildReticle() {
        let ring = SCNTorus(ringRadius: 0.018, pipeRadius: 0.0022)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.35, green: 0.9, blue: 1, alpha: 1)
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        ring.materials = [material]
        reticle.geometry = ring
        reticle.renderingOrder = 100
        reticle.simdPosition = SIMD3(0, 0, -1.2)
        reticle.simdEulerAngles = SIMD3(.pi / 2, 0, 0)
    }

    private func attachOverlays() {
        experience.rig.head.addChildNode(reticle)
        experience.rig.body.addChildNode(exitPanel.node)
        (workspace == nil ? experience.rig.body : handRig.body).addChildNode(models.root)
        placeExit()
    }

    private func placeExit() {
        switch experience.exitPlacement {
        case .floor:
            exitPanel.node.simdPosition = SIMD3(0, -1.05, -0.75)
            exitPanel.node.simdEulerAngles = SIMD3(-0.95, 0, 0)
        case .above:
            exitPanel.node.simdPosition = SIMD3(0, 1.25, -0.8)
            exitPanel.node.simdEulerAngles = SIMD3(1, 0, 0)
        }
    }

    private func updateReticle(hasHands: Bool) {
        exitPanel.node.isHidden = !isStereo
        // As janelas têm cursor próprio, e com as mãos quem aponta é o raio.
        reticle.isHidden = windows != nil || hasHands || (selector.current == nil && !isStereo)
        // O anel se fecha conforme o tempo de permanência passa.
        reticle.simdScale = SIMD3(repeating: selector.current == nil ? 0.45 : 1.5 - 1.1 * selector.progress)
    }

    private func countFrame(_ elapsed: Float) {
        frameCount += 1
        frameTime += elapsed
        guard frameTime >= 1 else { return }
        let value = Int((Float(frameCount) / frameTime).rounded())
        if framesPerSecond != value { framesPerSecond = value }
        frameCount = 0
        frameTime = 0
    }
}
