import SceneKit

/// Mede a mão aberta e a pinça em poucos segundos.
struct HandCalibrationFlow {
    enum Step: Int {
        case open, pinch, done
    }

    static let holdTime: Float = 0.9

    private(set) var step = Step.open
    /// 0...1 do passo atual.
    private(set) var progress: Float = 0
    private(set) var result: HandCalibration?
    private var samples: [Float] = []
    private var openGap: Float = 0

    /// `gap` é a distância entre polegar e indicador em metros. Nil sem mão à vista.
    mutating func update(gap: Float?, isOpen: Bool, elapsed: Float) {
        guard step != .done else { return }
        let isValid = switch step {
        case .open: gap != nil && isOpen
        case .pinch: gap.map { $0 < openGap * 0.5 } ?? false
        case .done: false
        }
        guard isValid, let gap else {
            progress = max(progress - elapsed * 2, 0)
            if progress == 0 { samples = [] }
            return
        }
        samples.append(gap)
        progress = min(progress + elapsed / Self.holdTime, 1)
        guard progress >= 1 else { return }
        // A mediana ignora os quadros em que a mão ainda estava se movendo.
        let middle = samples.sorted()[samples.count / 2]
        samples = []
        progress = 0
        if step == .open {
            openGap = middle
            step = .pinch
        } else if let value = HandCalibration.measured(closed: middle, open: openGap) {
            result = value
            step = .done
        } else {
            step = .open
        }
    }
}

/// Calibração rápida das mãos, aberta na primeira entrada em VR e pelos Ajustes.
@MainActor
final class HandCalibrationExperience: Experience {
    private static let skipTarget = "maos.pular"

    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    private(set) var nextKind: ExperienceKind?
    private let context: ExperienceContext
    private var flow = HandCalibrationFlow()
    private let title = TextPanel(width: 1.7, height: 0.5, fontSize: 70)
    private let skip = TextPanel(width: 0.5, height: 0.18, fontSize: 90)
    private let bar = SCNNode(geometry: SCNPlane(width: 1.5, height: 0.035))
    private var doneTime: Float = 0
    private var emptyTime: Float = 0

    init(context: ExperienceContext) {
        self.context = context
        _ = EnvironmentStage.dress(scene, context.store.settings.environment)
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        title.node.simdPosition = SIMD3(0, 1.95, -2.2)
        scene.rootNode.addChildNode(title.node)
        skip.show("PULAR")
        skip.node.simdPosition = SIMD3(0, 2.6, -2.2)
        scene.rootNode.addChildNode(skip.node)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = NeonUIColor.cyan
        bar.geometry?.materials = [material]
        bar.simdPosition = SIMD3(0, 1.62, -2.18)
        scene.rootNode.addChildNode(bar)
        refresh(hasHand: false)
    }

    var gazeTargets: [GazeTarget] {
        flow.step == .done ? [] : [GazeTarget(id: Self.skipTarget, position: skip.node.simdWorldPosition, radius: 0.22)]
    }

    func update(_ frame: FrameContext) {
        if frame.activatedTarget == Self.skipTarget { finish() }
        let hand = frame.hands.right ?? frame.hands.left
        // Sem câmera ou sem mãos à vista, a calibração não prende ninguém.
        emptyTime = hand == nil ? emptyTime + frame.elapsed : 0
        let status = context.services.hands.status
        #if DEBUG
        if LaunchOptions.showsDemoHands { return refresh(hasHand: true) }
        #endif
        if emptyTime > 20 || status == .cameraDenied || status == .unavailable || status == .modelFailed { finish() }
        let scale = Float(context.store.settings.handScale)
        let gap = hand.flatMap { $0.joints.isEmpty ? nil : $0.joints.distance(.thumbTip, .indexTip) / scale }
        let before = flow.step
        flow.update(gap: gap, isOpen: hand?.gesture == .openPalm, elapsed: frame.elapsed)
        if flow.step != before { context.play(flow.step == .done ? .discover : .collect) }
        if flow.step == .done {
            if let result = flow.result { context.store.settings.handCalibration = result }
            doneTime += frame.elapsed
            if doneTime > 1.4 { finish() }
        }
        refresh(hasHand: hand != nil)
    }

    private func finish() {
        context.store.settings.hasCalibratedHands = true
        nextKind = context.afterCalibration
    }

    private func refresh(hasHand: Bool) {
        bar.simdScale = SIMD3(max(flow.step == .done ? 1 : flow.progress, 0.001), 1, 1)
        switch flow.step {
        case .open: title.show(hasHand ? "1 de 2: abra bem a mão\nDedos esticados e separados" : "Mostre uma mão para a câmera\nA câmera traseira precisa estar descoberta")
        case .pinch: title.show("2 de 2: junte polegar e indicador\nSegure a pinça por um instante")
        case .done: title.show("Mãos calibradas\nMão aberta e parada abre o menu")
        }
    }
}
