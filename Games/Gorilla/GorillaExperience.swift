import SceneKit
import UIKit

/// Apple Gorilla Z: pega-pega de gorilas em que se anda com os braços.
@MainActor
final class GorillaExperience: Experience {
    static let playerCount = 6
    /// Os braços do gorila são mais longos: a mão alcança o chão sem sair da vista da câmera.
    static let armReach: Float = 1.7
    static let botNames = ["Maçã", "Mirtilo", "Banana", "Kiwi", "Uva"]
    private static let targetPrefix = "gorila."
    private static let lobbyEye: Float = 1.25

    let scene = SCNScene()
    let rig = ViewerRig(farPlane: 240)
    private(set) var match: TagMatch?
    private(set) var locomotion = GorillaLocomotion(position: .zero)
    private(set) var arena: GorillaArena?

    private let context: ExperienceContext
    private var arenas: [String: GorillaArena] = [:]
    private var lights = SCNNode()
    private var firstMap = GorillaMap.canyon
    private var turn: Float = 0
    private var hasTurned = false
    private var smoothedHands: [SIMD3<Float>?] = [nil, nil]

    private let playerAvatar = GorillaAvatar(color: GorillaAvatar.furColors[0])
    private let botAvatars = (1..<GorillaExperience.playerCount).map { GorillaAvatar(color: GorillaAvatar.furColors[$0]) }
    private var playerGait = GorillaGait()
    private var botGaits = Array(repeating: GorillaGait(), count: GorillaExperience.playerCount - 1)
    private var bots: [GorillaBot] = []
    private var spawns: [Int] = []
    private var threat: [Int32] = []
    private var prey: [Int32] = []
    private var fieldTimer: Float = 0
    private var generator = SeededGenerator(seed: UInt64.random(in: 0...UInt64.max))

    private let lobby = SCNNode()
    private var cards: [(map: GorillaMap, node: SCNNode)] = []
    private let notes = TextPanel(width: 1.9, height: 0.62, fontSize: 60)
    private let hud = TextPanel(width: 0.78, height: 0.17, fontSize: 74)
    private let message = TextPanel(width: 1.0, height: 0.26, fontSize: 92)
    private var hudYaw: Float = 0
    private var messageTime: Float = 0
    private var time: Float = 0
    private let haptics = UIImpactFeedbackGenerator(style: .medium)

    init(context: ExperienceContext) {
        self.context = context
        scene.rootNode.addChildNode(rig.body)
        scene.rootNode.addChildNode(playerAvatar.root)
        playerAvatar.showOnlyArms()
        for avatar in botAvatars { scene.rootNode.addChildNode(avatar.root) }
        for panel in [hud, message] {
            onTop(panel.node, order: 70)
            rig.body.addChildNode(panel.node)
        }
        buildLobby()
        openLobby(text: "COMO JOGAR\nMostre as mãos para a câmera e empurre o chão para andar.\nEmpurre com força para pular. Vale agarrar parede e árvore.")
        #if DEBUG
        // O CI abre direto em um mapa para fotografar a partida.
        if let map = UserDefaults.standard.string(forKey: "mapa").flatMap(GorillaMap.init(rawValue:)) { start(map) }
        #endif
    }

    // MARK: Experience

    var showsControllers: Bool { match == nil }

    /// Na partida o chão fica perto dos olhos, então Sair vai para o alto.
    var exitPlacement: ExitPlacement { match == nil ? .floor : .above }

    var gazeTargets: [GazeTarget] {
        guard match == nil else { return [] }
        return cards.map {
            GazeTarget(id: Self.targetPrefix + $0.map.rawValue, position: $0.node.simdWorldPosition, radius: 0.42)
        }
    }

    func update(_ frame: FrameContext) {
        time += frame.elapsed
        messageTime -= frame.elapsed
        message.node.isHidden = messageTime <= 0
        if match == nil {
            updateLobby(frame)
        } else {
            updateMatch(frame)
        }
    }

    func stop() { recordScore() }

    // MARK: Sala inicial

    private func buildLobby() {
        rig.body.addChildNode(lobby)
        let title = TextPanel(width: 1.7, height: 0.34, fontSize: 110)
        title.show("APPLE GORILLA Z\nEscolha o primeiro mapa")
        place(title.node, yaw: 0, pitch: 0.36, distance: 2.5)
        place(notes.node, yaw: 0, pitch: -0.42, distance: 2.2)
        for panel in [title, notes] {
            onTop(panel.node, order: 60)
            lobby.addChildNode(panel.node)
        }
        for (index, map) in [GorillaMap.canyon, .caves, .forest].enumerated() {
            let card = SCNNode()
            let picture = SCNPlane(width: 0.96, height: 0.54)
            picture.cornerRadius = 0.05
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = SceneAssets.image(map.previewName, "jpg")
            picture.materials = [material]
            let pictureNode = SCNNode(geometry: picture)
            onTop(pictureNode, order: 58)
            card.addChildNode(pictureNode)
            let label = TextPanel(width: 0.7, height: 0.17, fontSize: 110)
            label.show(map.title.uppercased())
            label.node.simdPosition = SIMD3(0, -0.3, 0.03)
            onTop(label.node, order: 60)
            card.addChildNode(label.node)
            place(card, yaw: 0.46 * Float(1 - index), pitch: 0, distance: 2.4)
            lobby.addChildNode(card)
            cards.append((map, card))
        }
    }

    private func openLobby(text: String) {
        match = nil
        lobby.isHidden = false
        hud.node.isHidden = true
        playerAvatar.root.isHidden = true
        // Com o pacote do usuário, a sala é o lobby dele; sem ele, a floresta.
        let name = GorillaPack.url(for: GorillaArena.lobbyName) == nil ? GorillaMap.forest.assetName : GorillaArena.lobbyName
        show(prepare(name, needsPaths: name != GorillaArena.lobbyName), map: .forest)
        let floor = arena?.originFloor ?? 0
        turn = 0
        rig.body.simdPosition = SIMD3(0, floor + Self.lobbyEye, 0)
        rig.body.simdOrientation = HeadMath.identity
        notes.show(text)
        for (index, avatar) in botAvatars.enumerated() {
            avatar.root.isHidden = index > 1
            avatar.setInfected(index == 1)
        }
    }

    private func updateLobby(_ frame: FrameContext) {
        let floor = arena?.originFloor ?? 0
        for (index, avatar) in botAvatars.prefix(2).enumerated() {
            let side: Float = index == 0 ? -1 : 1
            let position = SIMD3(side * 1.25, floor + GorillaAvatar.standHeight + 0.02 * sin(time * 2 + side), -1.5)
            let facing = simd_quatf(angle: .pi + side * -0.7, axis: SIMD3(0, 1, 0))
            // Um acena, o outro apoia as duas mãos.
            let wave = index == 0 ? SIMD3(0.42, 0.42 + 0.08 * sin(time * 5), -0.25) : SIMD3(0.36, -0.3, -0.2)
            avatar.pose(position: position, orientation: facing, gaze: HeadMath.identity, hands: [
                (position + facing.act(SIMD3(-0.36, -0.3, -0.2)), true), (position + facing.act(wave), index == 1)
            ])
        }
        guard let target = frame.activatedTarget, target.hasPrefix(Self.targetPrefix),
              let map = GorillaMap(rawValue: String(target.dropFirst(Self.targetPrefix.count))) else { return }
        start(map)
    }

    // MARK: Partida

    func start(_ map: GorillaMap) {
        firstMap = map
        match = TagMatch(playerCount: Self.playerCount, seed: generator.next())
        lobby.isHidden = true
        hud.node.isHidden = false
        playerAvatar.root.isHidden = false
        for avatar in botAvatars { avatar.root.isHidden = false }
        beginRound(on: map)
    }

    private func beginRound(on map: GorillaMap) {
        let next = prepare(map.assetName)
        guard next.nav.nodes.count >= Self.playerCount else {
            openLobby(text: "MAPA SEM CHÃO\nNão achei onde pisar neste mapa. Escolha outro.")
            return
        }
        show(next, map: map)
        spawns = next.nav.spawns(count: Self.playerCount)
        bots = spawns.dropFirst().enumerated().map { index, node in
            GorillaBot(node: node, nav: next.nav, pace: 0.92 + Float(index) * 0.04)
        }
        fieldTimer = 0
        smoothedHands = [nil, nil]
        respawn()
        announceRound(map)
        paintInfected()
    }

    private func announceRound(_ map: GorillaMap) {
        guard let match else { return }
        let starter = match.players.firstIndex(where: \.isInfected) ?? 0
        let text = starter == 0 ? "Você começa em lava: pegue os outros!" : "\(name(starter)) começa em lava. Fuja!"
        announce("ROUND \(match.round): \(map.title.uppercased())\n\(text)", for: TagMatch.countdownLength)
    }

    private func respawn() {
        guard let nav = arena?.nav, let spawn = spawns.first else { return }
        let node = nav.nodes[spawn]
        let center: SIMD3<Float> = nav.nodes.reduce(.zero, +) / Float(nav.nodes.count)
        let ahead = center - node
        turn = simd_length(SIMD2(ahead.x, ahead.z)) > 1 ? atan2(-ahead.x, -ahead.z) : 0
        locomotion = GorillaLocomotion(position: node + SIMD3(0, 0.25, 0))
    }

    private func updateMatch(_ frame: FrameContext) {
        guard let arena, var match else { return }
        snapTurn(frame.input)
        let facing = HeadMath.rotation(turn, 0, 1, 0)
        let head = facing.act(frame.pose.position)
        let gazeYaw = HeadMath.angles(of: frame.pose.orientation).yaw

        var input = GorillaLocomotion.Input(head: head)
        for (index, hand) in Hand.allCases.enumerated() {
            input.hands[index] = reach(index, frame.hands[hand], frame: frame).map { facing.act($0) }
        }
        let stick = frame.input.left.stick
        var push = SIMD3(stick.x, 0, -stick.y)
        if frame.isHolding, frame.hands.isEmpty { push = SIMD3(0, 0, -1) }
        input.drive = HeadMath.rotation(turn + gazeYaw, 0, 1, 0).act(push) * GorillaLocomotion.walkSpeed
        // A pinça também conta como toque: com as mãos visíveis, quem pula é o empurrão.
        input.isJumping = frame.isSelected && frame.hands.isEmpty

        for event in locomotion.update(elapsed: frame.elapsed, input: input, world: arena.world) { feel(event) }
        if locomotion.position.y < arena.world.low.y - 5 { respawn() }
        rig.body.simdPosition = locomotion.position
        rig.body.simdOrientation = HeadMath.rotation(turn, 0, 1, 0)

        let chest = locomotion.position + head - SIMD3(0, GorillaAvatar.eyeHeight, 0)
        posePlayer(chest: chest, yaw: turn + gazeYaw, elapsed: frame.elapsed)
        moveBots(match, chest: chest, elapsed: frame.elapsed)

        let events = match.update(elapsed: frame.elapsed, touches: touches(match, chest: chest))
        self.match = match
        for event in events { handle(event) }
        updateHUD(frame, gazeYaw: gazeYaw)
    }

    /// Mão em relação à origem do corpo, com o braço alongado e sem os degraus da câmera.
    private func reach(_ index: Int, _ hand: TrackedHand?, frame: FrameContext) -> SIMD3<Float>? {
        guard let hand else {
            smoothedHands[index] = nil
            return nil
        }
        let target = frame.pose.position + (hand.pose.position - frame.pose.position) * Self.armReach
        guard let last = smoothedHands[index] else {
            smoothedHands[index] = target
            return target
        }
        let value = last + (target - last) * (1 - exp(-38 * frame.elapsed))
        smoothedHands[index] = value
        return value
    }

    /// Analógico direito gira em passos de 45 graus, sem enjoo.
    private func snapTurn(_ input: ControllerInput) {
        let tilt = input.right.stick.x
        if abs(tilt) > 0.75, !hasTurned {
            turn -= tilt > 0 ? .pi / 4 : -.pi / 4
            hasTurned = true
        } else if abs(tilt) < 0.4 {
            hasTurned = false
        }
    }

    private func feel(_ event: GorillaLocomotion.Event) {
        switch event {
        case .handTouched(_, let speed):
            guard speed > 0.012 else { return }
            context.play(.step)
            if context.store.settings.hapticsEnabled { haptics.impactOccurred(intensity: CGFloat(min(0.35 + speed * 5, 1))) }
        case .launched: break
        case .jumped: context.play(.jump)
        }
    }

    private func posePlayer(chest: SIMD3<Float>, yaw: Float, elapsed: Float) {
        let facing = HeadMath.rotation(yaw, 0, 1, 0)
        let speed = simd_length(SIMD2(locomotion.velocity.x, locomotion.velocity.z))
        let steps = playerGait.step(
            elapsed: elapsed, speed: speed, ground: -GorillaAvatar.standHeight + 0.09, isAirborne: !locomotion.isGrounded
        )
        let hands = zip(locomotion.hands, steps).map { hand, step in
            hand.isTracked ? (hand.position, hand.isTouching) : (chest + facing.act(step.target), step.isPlanted)
        }
        playerAvatar.pose(position: chest, orientation: facing, gaze: HeadMath.identity, hands: hands.map { (target: $0.0, isPlanted: $0.1) })
    }

    // MARK: Bots

    private func moveBots(_ match: TagMatch, chest: SIMD3<Float>, elapsed: Float) {
        guard let nav = arena?.nav else { return }
        let isPlaying = match.phase == .playing
        fieldTimer -= elapsed
        if fieldTimer <= 0 {
            fieldTimer = 0.35
            var nodes = [nav.nearestNode(to: chest)]
            nodes += bots.map(\.node)
            threat = nav.distances(from: nodes.indices.filter { match.players[$0].isInfected }.map { nodes[$0] })
            prey = nav.distances(from: nodes.indices.filter { !match.players[$0].isInfected }.map { nodes[$0] })
        }
        for index in bots.indices {
            if isPlaying {
                bots[index].update(
                    elapsed: elapsed, isHunter: match.players[index + 1].isInfected, threat: threat, prey: prey,
                    nav: nav, generator: &generator
                )
            } else {
                bots[index].rest(elapsed: elapsed)
            }
            let bot = bots[index]
            let position = chestPosition(bot)
            let facing = HeadMath.rotation(bot.yaw, 0, 1, 0) * HeadMath.rotation(-0.22 * min(bot.speed / 4, 1), 1, 0, 0)
            let steps = botGaits[index].step(
                elapsed: elapsed, speed: bot.speed, ground: -GorillaAvatar.standHeight - bot.lift, isAirborne: bot.lift > 0.25
            )
            let level = HeadMath.rotation(bot.yaw, 0, 1, 0)
            botAvatars[index].pose(
                position: position, orientation: facing, gaze: HeadMath.rotation(0.18, 1, 0, 0),
                hands: steps.map { (target: position + level.act($0.target), isPlanted: $0.isPlanted) }
            )
        }
    }

    private func chestPosition(_ bot: GorillaBot) -> SIMD3<Float> {
        bot.position + SIMD3(0, GorillaAvatar.standHeight + bot.lift, 0)
    }

    /// Pares em que quem está em lava encostou em alguém livre.
    private func touches(_ match: TagMatch, chest: SIMD3<Float>) -> [(Int, Int)] {
        guard match.phase == .playing else { return [] }
        let chests = [chest] + bots.map(chestPosition)
        var result: [(Int, Int)] = []
        for tagger in chests.indices where match.players[tagger].isInfected {
            for victim in chests.indices where !match.players[victim].isInfected {
                var isNear = simd_distance(chests[tagger], chests[victim]) < 1.05
                if tagger == 0 {
                    isNear = isNear || locomotion.hands.contains {
                        $0.isTracked && simd_distance($0.position, chests[victim]) < 0.55
                    }
                }
                if isNear { result.append((tagger, victim)) }
            }
        }
        return result
    }

    // MARK: Regras e textos

    private func handle(_ event: TagMatch.Event) {
        guard let match else { return }
        switch event {
        case .started:
            context.play(.discover)
            announce(match.players[0].isInfected ? "PEGUE TODOS!" : "FUJA!", for: 1.5)
        case .tagged(let tagger, let victim):
            paintInfected()
            if victim == 0 {
                context.play(.crash)
                announce("\(name(tagger)) PEGOU VOCÊ!\nAgora você também pega.", for: 2.5)
            } else if tagger == 0 {
                context.play(.collect)
                announce("VOCÊ PEGOU \(name(victim).uppercased())!\n+\(TagMatch.tagPoints) pontos", for: 1.8)
            }
        case .roundEnded(let survivors):
            context.play(.discover)
            recordScore()
            let result = survivors == 0 ? "A lava pegou todo mundo." : survivors == 1 ? "1 gorila escapou." : "\(survivors) gorilas escaparam."
            announce("FIM DO ROUND \(match.round)\n\(result)\nVocê está em \(match.rank(of: 0))º com \(match.players[0].points) pontos", for: TagMatch.resultLength)
        case .nextRound:
            beginRound(on: firstMap.following(match.round - 1))
        case .finished:
            recordScore()
            let order = match.players.indices.sorted { match.players[$0].points > match.players[$1].points }
            let table = order.prefix(3).enumerated().map { "\($0 + 1)º \(name($1)): \(match.players[$1].points)" }.joined(separator: "   ")
            openLobby(text: "VOCÊ FICOU EM \(match.rank(of: 0))º LUGAR\n\(table)\nEscolha um mapa para jogar de novo.")
        }
    }

    private func name(_ index: Int) -> String { index == 0 ? "Você" : Self.botNames[index - 1] }

    private func paintInfected() {
        guard let match else { return }
        playerAvatar.setInfected(match.players[0].isInfected)
        for (index, avatar) in botAvatars.enumerated() { avatar.setInfected(match.players[index + 1].isInfected) }
        fieldTimer = 0
    }

    private func recordScore() {
        if let match { context.library.recordScore(match.players[0].points, for: .gorilla) }
    }

    private func announce(_ text: String, for duration: Float) {
        message.show(text)
        messageTime = duration
        message.node.isHidden = false
    }

    private func updateHUD(_ frame: FrameContext, gazeYaw: Float) {
        guard let match else { return }
        var gap = gazeYaw - hudYaw
        gap -= (gap / (2 * .pi)).rounded() * 2 * .pi
        // O painel acompanha o olhar com atraso, o que cansa menos do que ficar preso nele.
        hudYaw += gap * min(frame.elapsed * 6, 1)
        let facing = HeadMath.rotation(hudYaw, 0, 1, 0)
        hud.node.simdPosition = frame.pose.position + facing.act(SIMD3(0, 0.5, -1.3))
        hud.node.simdOrientation = facing * HeadMath.rotation(0.3, 1, 0, 0)
        message.node.simdPosition = frame.pose.position + facing.act(SIMD3(0, 0.16, -1.35))
        message.node.simdOrientation = facing

        let seconds = max(Int(match.clock.rounded(.up)), 0)
        let clock = match.phase == .playing ? "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)" : "\(seconds)"
        let state = match.players[0].isInfected ? "LAVA" : "LIVRE"
        hud.show("\(clock)   \(state)\nRound \(match.round)/\(TagMatch.roundCount)   \(match.freeCount) livres   \(match.players[0].points) pontos")
    }

    // MARK: Cena

    private func prepare(_ name: String, needsPaths: Bool = true) -> GorillaArena {
        if let ready = arenas[name] { return ready }
        let created = GorillaArena(assetName: name, needsPaths: needsPaths)
        arenas[name] = created
        return created
    }

    private func show(_ next: GorillaArena, map: GorillaMap) {
        arena?.node.removeFromParentNode()
        lights.removeFromParentNode()
        lights = SCNNode()
        map.light(scene, in: lights)
        scene.rootNode.addChildNode(lights)
        scene.rootNode.addChildNode(next.node)
        arena = next
    }

    private func place(_ node: SCNNode, yaw: Float, pitch: Float, distance: Float) {
        let facing = HeadMath.orientation(HeadAngles(yaw: yaw, pitch: pitch))
        node.simdPosition = facing.act(SIMD3(0, 0, -distance))
        node.simdOrientation = facing
    }

    /// Textos aparecem por cima do mapa mesmo quando há uma parede perto.
    private func onTop(_ node: SCNNode, order: Int) {
        node.renderingOrder = order
        node.geometry?.firstMaterial?.readsFromDepthBuffer = false
        node.geometry?.firstMaterial?.writesToDepthBuffer = false
    }
}
