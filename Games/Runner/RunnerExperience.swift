import SceneKit

/// Neon Runner: o mundo vem até o jogador, que fica sempre perto da origem.
@MainActor
final class RunnerExperience: Experience {
    private static let segmentLength: Float = 24
    private static let restartTarget = "runner.reiniciar"

    let scene = SkyStyle.night.makeScene()
    let rig = ViewerRig(farPlane: 220)

    private let context: ExperienceContext
    private var game = RunnerGame()
    private var segments: [SCNNode] = []
    private var nodes: [Int: SCNNode] = [:]
    private let hud = TextPanel(width: 1.9, height: 0.42, fontSize: 78)
    private let message = TextPanel(width: 2.4, height: 1.05, fontSize: 88)
    private var spin: Float = 0
    /// Exige voltar a cabeça ao centro antes de outra troca de faixa por inclinação.
    private var isTilted = false
    private var isStickHeld = false

    init(context: ExperienceContext) {
        self.context = context
        scene.fogColor = UIColor(red: 0.2, green: 0.14, blue: 0.45, alpha: 1)
        scene.fogStartDistance = 55
        scene.fogEndDistance = 165
        for index in 0..<8 {
            let segment = SceneAssets.model(index.isMultiple(of: 2) ? "RunnerSegmentA" : "RunnerSegmentB")
            scene.rootNode.addChildNode(segment)
            segments.append(segment)
        }
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.7, 0)
        hud.node.simdPosition = SIMD3(0, 3.5, -6)
        message.node.simdPosition = SIMD3(0, 2.05, -4)
        scene.rootNode.addChildNode(hud.node)
        scene.rootNode.addChildNode(message.node)
        refresh()
    }

    var gazeTargets: [GazeTarget] {
        guard game.phase == .over else { return [] }
        return [GazeTarget(id: Self.restartTarget, position: message.node.simdWorldPosition, radius: 0.8)]
    }

    func update(_ frame: FrameContext) {
        if game.phase == .over {
            if frame.isSelected || frame.activatedTarget == Self.restartTarget { restart() }
            return
        }
        let events = game.update(elapsed: frame.elapsed, move: move(frame), jump: wantsJump(frame))
        for event in events {
            switch event {
            case .started: context.play(.select)
            case .jumped: context.play(.jump)
            case .collected: context.play(.collect)
            case .crashed:
                context.play(.crash)
                context.library.recordScore(game.score, for: .runner)
            }
        }
        spin += frame.elapsed * 2.5
        refresh()
    }

    func stop() {
        if game.phase == .running { context.library.recordScore(game.score, for: .runner) }
    }

    private func restart() {
        nodes.values.forEach { $0.removeFromParentNode() }
        nodes = [:]
        game = RunnerGame()
        refresh()
    }

    /// Deslize, analógico ou inclinação da cabeça para o lado.
    private func move(_ frame: FrameContext) -> Int {
        if frame.swipe != 0 { return frame.swipe }
        let stick = frame.input.strongestStick.x
        if abs(stick) < 0.35 { isStickHeld = false }
        if abs(stick) > 0.6, !isStickHeld {
            isStickHeld = true
            return stick > 0 ? 1 : -1
        }
        let roll = HeadMath.angles(of: frame.pose.orientation).roll
        if abs(roll) < 0.12 { isTilted = false }
        if abs(roll) > 0.26, !isTilted {
            isTilted = true
            return roll > 0 ? -1 : 1
        }
        return 0
    }

    /// Toque, botão ou olhar rápido para cima.
    private func wantsJump(_ frame: FrameContext) -> Bool {
        frame.isSelected || frame.input.right.secondary
            || HeadMath.angles(of: frame.pose.orientation).pitch > 0.42
    }

    private func refresh() {
        rig.body.simdPosition = SIMD3(game.offset, 1.7 + game.height, 0)

        let length = Self.segmentLength
        let first = Int(game.distance / length) - 1
        for (slot, segment) in segments.enumerated() {
            // Cada trecho ocupa sempre a mesma vaga, então só salta quando já ficou para trás.
            let count = segments.count
            let lap = first + ((slot - first) % count + count) % count
            segment.simdPosition = SIMD3(0, 0, game.distance - Float(lap) * length)
        }

        var alive: Set<Int> = []
        for item in game.items {
            alive.insert(item.id)
            let node = nodes[item.id] ?? makeNode(for: item)
            let floats = item.kind == .crystal
            node.simdPosition = SIMD3(
                Float(item.lane) * RunnerGame.laneWidth, floats ? 1.05 : 0, game.distance - item.distance
            )
            if floats { node.simdEulerAngles.y = spin }
        }
        for (id, node) in nodes where !alive.contains(id) {
            node.removeFromParentNode()
            nodes[id] = nil
        }

        hud.show("\(game.score) pontos\n\(game.crystals) cristais")
        switch game.phase {
        case .countdown:
            message.show("\(Int(game.countdown.rounded(.up)))\nIncline a cabeça para trocar de faixa\nOlhe para cima para pular")
        case .running:
            message.show("")
        case .over:
            let best = context.library.bestScore(for: .runner)
            message.show("Fim da corrida\n\(game.score) pontos (recorde: \(max(best, game.score)))\nOlhe aqui ou toque para recomeçar")
        }
    }

    private func makeNode(for item: RunnerGame.Item) -> SCNNode {
        let name = switch item.kind {
        case .barrier: "Barrier"
        case .wall: "Wall"
        case .crystal: "Crystal"
        }
        let node = SceneAssets.part(name, of: "RunnerProps")
        scene.rootNode.addChildNode(node)
        nodes[item.id] = node
        return node
    }
}
