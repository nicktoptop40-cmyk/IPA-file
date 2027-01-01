import SceneKit

/// Central VR: painéis em arco, escolhidos pelo olhar, e barra de sistema móvel.
@MainActor
final class VRHomeExperience: Experience {
    private static let barTarget = "central.barra"
    private static let recenterTarget = "central.centralizar"
    private static let barDistance: Float = 1.7

    private struct Card {
        var kind: ExperienceKind
        var node: SCNNode
    }

    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    private(set) var nextKind: ExperienceKind?
    private(set) lazy var stage: EnvironmentStage? = EnvironmentStage(scene: scene)

    private let context: ExperienceContext
    private var cards: [Card] = []
    private let bar = SCNNode()
    private let barText = TextPanel(width: 1.36, height: 0.14, fontSize: 56, hasBackground: false, color: NeonUIColor.ink)
    private let recenter = SCNNode()
    private var isMovingBar = false
    private var time: Float = 0

    init(context: ExperienceContext) {
        self.context = context
        stage?.apply(context.store.settings.environment)
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)

        let content: [(ExperienceKind, String)] = [
            (.apps, "IconApps"), (.gorilla, "IconGames"), (.runner, "IconGames"), (.space, "IconVR"), (.arena, "IconSettings"),
            (.cinema, "IconVR")
        ]
        for (index, entry) in content.enumerated() {
            let yaw = [0, 0.62, -0.62, 1.24, -1.24, 1.86][index] as Float
            let node = makeCard(entry.0, icon: entry.1)
            place(node, yaw: yaw, pitch: 0.03, distance: 2.9)
            scene.rootNode.addChildNode(node)
            cards.append(Card(kind: entry.0, node: node))
        }

        bar.addChildNode(SceneAssets.model("SystemBar3D"))
        barText.node.simdPosition = SIMD3(0, 0, 0.02)
        paintBarText()
        bar.addChildNode(barText.node)
        bar.simdScale = SIMD3(repeating: 0.8)
        scene.rootNode.addChildNode(bar)
        placeBar(context.store.settings.spatialBar)

        let label = TextPanel(width: 0.62, height: 0.18, fontSize: 86)
        label.show("CENTRALIZAR")
        recenter.addChildNode(label.node)
        place(recenter, yaw: 0, pitch: 0.52, distance: 2.4)
        scene.rootNode.addChildNode(recenter)
    }

    var gazeTargets: [GazeTarget] {
        if isMovingBar { return [] }
        var targets = cards.map {
            GazeTarget(id: $0.kind.rawValue, position: $0.node.simdWorldPosition, radius: 0.62)
        }
        targets.append(GazeTarget(id: Self.barTarget, position: bar.simdWorldPosition, radius: 0.26))
        targets.append(GazeTarget(id: Self.recenterTarget, position: recenter.simdWorldPosition, radius: 0.28))
        return targets
    }

    func update(_ frame: FrameContext) {
        time += frame.elapsed
        for (index, card) in cards.enumerated() {
            card.node.simdPosition.y += sin(time * 1.1 + Float(index)) * 0.0004
        }
        paintBarText()

        if isMovingBar {
            moveBar(frame)
        } else if let activated = frame.activatedTarget {
            switch activated {
            case Self.barTarget: startMovingBar()
            case Self.recenterTarget: context.services.tracker.recenter()
            default: nextKind = ExperienceKind(rawValue: activated)
            }
        }
    }

    // MARK: Barra de sistema

    private var moveTime: Float = 0

    private func startMovingBar() {
        isMovingBar = true
        moveTime = 0
    }

    /// A barra segue o olhar. Um toque, um botão ou quatro segundos soltam a barra.
    private func moveBar(_ frame: FrameContext) {
        moveTime += frame.elapsed
        let gaze = rig.gaze
        let direction = SpatialBarDirection(
            yaw: atan2(-gaze.x, -gaze.z) * 180 / .pi,
            pitch: min(max(asin(min(max(gaze.y, -1), 1)) * 180 / .pi, -50), 50)
        )
        placeBar(direction)
        if frame.isSelected || moveTime > 4 {
            isMovingBar = false
            context.store.settings.spatialBar = direction
            context.play(.select)
        }
    }

    private func placeBar(_ direction: SpatialBarDirection) {
        place(bar, yaw: direction.yaw * .pi / 180, pitch: direction.pitch * .pi / 180, distance: Self.barDistance)
    }

    private func paintBarText() {
        let services = context.services
        let time = ClockFormatter.time(.now, uses24Hour: context.store.settings.uses24HourClock)
        let date = ClockFormatter.shortDate(.now)
        barText.show("\(time)   \(date)   \(services.network.status.label)   Bateria \(services.battery.reading.label)")
    }

    // MARK: Montagem

    private func makeCard(_ kind: ExperienceKind, icon: String) -> SCNNode {
        let node = SCNNode()
        let panel = SceneAssets.model("HoloPanel")
        panel.simdScale = SIMD3(repeating: 0.92)
        node.addChildNode(panel)

        let cover = SCNPlane(width: 1.36, height: 0.72)
        cover.cornerRadius = 0.06
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = SceneAssets.image(kind.coverName, "jpg")
        cover.materials = [material]
        let picture = SCNNode(geometry: cover)
        picture.simdPosition = SIMD3(0, 0.0, 0.02)
        node.addChildNode(picture)

        let label = TextPanel(width: 1.2, height: 0.24, fontSize: 64)
        label.show("\(kind.title)\n\(kind.summary)")
        label.node.simdPosition = SIMD3(0, -0.6, 0.1)
        node.addChildNode(label.node)

        let symbol = SceneAssets.part(icon, of: "Icons")
        symbol.simdPosition = SIMD3(0, 0.56, 0.08)
        node.addChildNode(symbol)
        return node
    }

    /// Posiciona em volta dos olhos, de frente para o usuário.
    private func place(_ node: SCNNode, yaw: Float, pitch: Float, distance: Float) {
        let turn = HeadMath.orientation(HeadAngles(yaw: yaw, pitch: pitch))
        node.simdPosition = SIMD3(0, 1.6, 0) + turn.act(SIMD3(0, 0, -distance))
        node.simdOrientation = turn
    }
}
