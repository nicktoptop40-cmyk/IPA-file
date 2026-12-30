import Observation
import SceneKit
import UIKit

/// Conduz a experiência aberta: lê sensores e controles, resolve o olhar e atualiza a cena.
@MainActor
@Observable
final class ExperienceSession {
    private static let exitTarget = "sessao.sair"

    private(set) var kind: ExperienceKind
    private(set) var framesPerSecond = 0
    private(set) var wantsToClose = false
    var isStereo: Bool

    @ObservationIgnored private(set) var experience: Experience
    @ObservationIgnored let context: ExperienceContext
    @ObservationIgnored var isHolding = false
    @ObservationIgnored private var hasTapped = false
    @ObservationIgnored private var pendingSwipe = 0
    @ObservationIgnored private var previousInput = ControllerInput()
    @ObservationIgnored private var selector = GazeSelector()
    @ObservationIgnored private let reticle = SCNNode()
    @ObservationIgnored private let exitPanel = TextPanel(width: 0.5, height: 0.2, fontSize: 110)
    @ObservationIgnored private var frameCount = 0
    @ObservationIgnored private var frameTime: Float = 0

    init(kind: ExperienceKind, isStereo: Bool, context: ExperienceContext) {
        self.kind = kind
        self.isStereo = isStereo
        self.context = context
        experience = kind.make(context)
        buildReticle()
        exitPanel.show("SAIR")
        attachOverlays()
    }

    func open(_ kind: ExperienceKind) {
        experience.stop()
        experience = kind.make(context)
        selector = GazeSelector()
        self.kind = kind
        attachOverlays()
        if kind.category != nil { context.library.recordGame(kind) }
    }

    func tap() { hasTapped = true }
    func swipe(_ direction: Int) { pendingSwipe = direction }

    func close() {
        experience.stop()
        context.services.tracker.stop()
        context.services.sound.stop()
        context.services.controllers.touch = ControllerInput()
    }

    func step(elapsed: Float, interface: UIInterfaceOrientation) {
        let settings = context.store.settings
        let rig = experience.rig
        rig.configure(lens: settings.lens)
        let pose = context.services.tracker.update(elapsed: elapsed, interface: interface, settings: settings)
        rig.apply(pose)

        let input = context.services.controllers.read()
        if input.left.menu && !previousInput.left.menu { context.services.tracker.recenter() }
        let isSelecting = hasTapped || (input.isSelecting && !previousInput.isSelecting)

        var targets = experience.gazeTargets
        if isStereo {
            targets.append(GazeTarget(id: Self.exitTarget, position: exitPanel.node.simdWorldPosition, radius: 0.2))
        }
        let activated = selector.update(
            targets: targets, eye: rig.eyePosition, gaze: rig.gaze,
            isSelecting: isSelecting, elapsed: elapsed, dwell: Float(settings.gazeDwell)
        )
        if activated != nil { context.play(.select) }

        experience.update(FrameContext(
            elapsed: elapsed, pose: pose, input: input, previousInput: previousInput,
            isSelected: isSelecting && activated == nil, isHolding: isHolding, swipe: pendingSwipe,
            activatedTarget: activated
        ))
        updateReticle()
        previousInput = input
        hasTapped = false
        pendingSwipe = 0
        countFrame(elapsed)

        if activated == Self.exitTarget {
            wantsToClose = true
        } else if let next = experience.nextKind {
            open(next)
        }
    }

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
        exitPanel.node.simdPosition = SIMD3(0, -1.05, -0.75)
        exitPanel.node.simdEulerAngles = SIMD3(-0.95, 0, 0)
    }

    private func updateReticle() {
        exitPanel.node.isHidden = !isStereo
        reticle.isHidden = selector.current == nil && !isStereo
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
