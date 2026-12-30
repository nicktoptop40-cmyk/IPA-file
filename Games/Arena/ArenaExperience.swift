import SceneKit

/// VR Arena: teste de orientação, leitura dos sensores e demonstração dos botões.
@MainActor
final class ArenaExperience: Experience {
    private static let recenterTarget = "arena.centralizar"

    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)

    private let context: ExperienceContext
    private let controllers = ControllerModels()
    private let target = SceneAssets.part("Target", of: "ArenaProps")
    private var test = OrientationTest()
    private let results = TextPanel(width: 1.7, height: 0.5, fontSize: 64)
    private let sensors = TextPanel(width: 1.35, height: 0.62, fontSize: 60)
    private let recenter = TextPanel(width: 0.75, height: 0.24, fontSize: 96)
    private var refreshTimer: Float = 1
    private var lastInput = ControllerInput()

    init(context: ExperienceContext) {
        self.context = context
        scene.rootNode.addChildNode(SceneAssets.model("HomeEnvironment"))
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        rig.body.addChildNode(controllers.root)
        target.simdScale = SIMD3(repeating: 0.8)
        scene.rootNode.addChildNode(target)

        place(results, SIMD3(0, 2.75, -3.2), yaw: 0)
        place(sensors, SIMD3(-1.75, 1.45, -2.5), yaw: 0.6)
        place(recenter, SIMD3(1.6, 1.4, -2.4), yaw: -0.6)
        recenter.show("CENTRALIZAR")
        refresh()
    }

    var gazeTargets: [GazeTarget] {
        [GazeTarget(id: Self.recenterTarget, position: recenter.node.simdWorldPosition, radius: 0.3)]
    }

    func update(_ frame: FrameContext) {
        controllers.update(frame.input)
        lastInput = frame.input
        if frame.activatedTarget == Self.recenterTarget {
            context.services.tracker.recenter()
        }
        if test.isFinished {
            if frame.isSelected { test = OrientationTest() }
        } else if test.update(elapsed: frame.elapsed, gaze: rig.gaze) {
            context.play(test.isFinished ? .discover : .collect)
            if test.isFinished {
                context.library.recordScore(Int((max(0, 10 - test.averageError) * 100).rounded()), for: .arena)
            }
        }
        if let direction = test.target {
            target.isHidden = false
            target.simdPosition = rig.eyePosition + direction * 3.4
            target.simdLook(at: rig.eyePosition, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, 1))
            target.simdScale = SIMD3(repeating: 0.8 - 0.3 * test.held / OrientationTest.holdTime)
        } else {
            target.isHidden = true
        }
        refreshTimer += frame.elapsed
        // Texto a 5 Hz: legível e barato.
        if refreshTimer >= 0.2 { refresh() }
    }

    private func place(_ panel: TextPanel, _ position: SIMD3<Float>, yaw: Float) {
        panel.node.simdPosition = position
        panel.node.simdEulerAngles = SIMD3(0, yaw, 0)
        scene.rootNode.addChildNode(panel.node)
    }

    private func refresh() {
        refreshTimer = 0
        if test.isFinished {
            results.show("Teste concluído\nErro médio \(format(test.averageError))° em \(format(test.elapsed)) s\nToque para repetir")
        } else {
            results.show("Alvo \(test.index + 1) de \(OrientationTest.directions.count)\nOlhe para o centro e segure")
        }
        let tracker = context.services.tracker
        let angles = tracker.angles
        let names = lastInput.activeNames
        sensors.show([
            tracker.status.label,
            "Yaw \(degrees(angles.yaw))°  Pitch \(degrees(angles.pitch))°  Roll \(degrees(angles.roll))°",
            "Botões: " + (names.isEmpty ? "nenhum" : names.joined(separator: ", "))
        ].joined(separator: "\n"))
    }

    private func degrees(_ radians: Float) -> Int {
        Int((radians * 180 / .pi).rounded())
    }

    private func format(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }
}
