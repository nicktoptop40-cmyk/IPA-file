import SceneKit

/// Punho esquerdo fechado vira analógico: o jogo anda na direção em que a mão se afasta.
struct FistStick {
    private var anchor: SIMD3<Float>?

    static let deadZone: Float = 0.02
    static let reach: Float = 0.10

    mutating func update(hand: TrackedHand?, headYaw: Float) -> SIMD2<Float> {
        guard let hand, hand.isFist else {
            anchor = nil
            return .zero
        }
        guard let anchor else {
            self.anchor = hand.pose.position
            return .zero
        }
        let move = simd_quatf(angle: -headYaw, axis: SIMD3(0, 1, 0)).act(hand.pose.position - anchor)
        let plane = SIMD2(move.x, -move.z)
        let distance = simd_length(plane)
        guard distance > Self.deadZone else { return .zero }
        return plane / distance * min((distance - Self.deadZone) / (Self.reach - Self.deadZone), 1)
    }
}

/// Mostra o SteamVR do PC no headset e devolve cabeça, mãos e botões.
@MainActor
final class PCExperience: Experience {
    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    private let context: ExperienceContext
    private let panel = TextPanel(width: 1.7, height: 0.42, fontSize: 64)
    private var walk = FistStick()

    var frame: LinkFrame? { context.services.pc.frame }

    init(context: ExperienceContext) {
        self.context = context
        scene.rootNode.addChildNode(SceneAssets.model("HomeEnvironment"))
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        panel.node.simdPosition = SIMD3(0, 1.7, -2.4)
        scene.rootNode.addChildNode(panel.node)
        connect()
    }

    private func connect() {
        let settings = context.store.settings
        // Abertura de cada olho. A largura usa a proporção de meia tela de um iPhone deitado.
        let vertical = Float(tan(settings.lens.fieldOfView * .pi / 360))
        let place = context.initialURL?.scheme == "roblox"
            ? context.initialURL?.absoluteString.components(separatedBy: "placeId=").last.flatMap(Int.init) : nil
        context.services.pc.connect(
            host: settings.pcHost, code: settings.pcCode, tangent: SIMD2(vertical * 1.09, vertical),
            eyeDistance: Float(settings.lens.separation / 1000), place: place
        )
    }

    func update(_ frame: FrameContext) {
        let status = context.services.pc.status
        panel.show("\(status.title)\n\(status.hint)")
        let yaw = HeadMath.angles(of: frame.pose.orientation).yaw
        let stick = walk.update(hand: frame.hands.left, headYaw: yaw)
        let hands = Hand.allCases.map { hand -> LinkHand in
            var input = hand == .left ? frame.input.left : frame.input.right
            if hand == .left, frame.hands.left?.isFist == true {
                input.stick = stick
                input.grip = 0
            }
            return LinkHand(pose: pose(of: hand, in: frame, yaw: yaw), input: input)
        }
        context.services.pc.send(head: frame.pose, hands: hands)
    }

    private func pose(of hand: Hand, in frame: FrameContext, yaw: Float) -> HandPose? {
        if let tracked = frame.hands[hand] {
            // O controle aponta para onde o raio do app aponta, com o giro da mão.
            let direction = Pointer.hand(hand, tracked, head: frame.pose).direction
            let back = -direction
            let side = simd_cross(tracked.pose.orientation.act(SIMD3(0, 1, 0)), back)
            guard simd_length(side) > 0.05 else { return tracked.pose }
            let right = simd_normalize(side)
            let matrix = simd_float3x3(right, simd_cross(back, right), back)
            return HandPose(position: tracked.pose.position, orientation: simd_quatf(matrix))
        }
        // Com um controle Bluetooth, as mãos descansam à frente do corpo.
        guard !context.services.controllers.names.isEmpty else { return nil }
        let turn = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        return HandPose(
            position: frame.pose.position + turn.act(SIMD3(hand.side * 0.2, -0.35, -0.35)), orientation: frame.pose.orientation
        )
    }

    func stop() {
        context.services.pc.disconnect()
    }
}
