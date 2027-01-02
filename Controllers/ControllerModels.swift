import SceneKit

/// As mãos do usuário dentro de uma cena: silhueta, esqueleto ou mãos de luva que seguram os controles 3D.
/// Com controles, os dedos envolvem o cabo e acompanham cada peça. Sem mãos à vista, ficam em repouso.
@MainActor
final class ControllerModels {
    private struct MovingPart {
        var hand: Hand
        var part: ControllerPart
        var node: SCNNode
        var position: SIMD3<Float>
        var orientation: simd_quatf
    }

    private var thumbs: [Hand: SIMD3<Float>] = [:]

    let root = SCNNode()
    private var holders: [Hand: SCNNode] = [:]
    private var rays: [Hand: SCNNode] = [:]
    private var parts: [MovingPart] = []
    private let visuals: [Hand: HandVisual] = [.left: HandVisual(.left), .right: HandVisual(.right)]

    init() {
        for hand in Hand.allCases {
            let model = SceneAssets.model(hand.modelName)
            root.addChildNode(model)
            holders[hand] = model
            for part in ControllerPart.allCases {
                guard let node = model.childNode(withName: part.nodeName(hand), recursively: true) else { continue }
                parts.append(MovingPart(
                    hand: hand, part: part, node: node,
                    position: node.simdPosition, orientation: node.simdOrientation
                ))
            }
            let ray = Self.makeRay(hand)
            root.addChildNode(ray)
            rays[hand] = ray
            if let visual = visuals[hand] { root.addChildNode(visual.root) }
        }
        update(ControllerInput())
    }

    var partCount: Int { parts.count }

    /// `showsResting` mantém na tela o controle cuja mão não está visível.
    func update(
        _ input: ControllerInput, hands: HandFrame = HandFrame(), pointers: [Pointer] = [], showsResting: Bool = true,
        style: HandStyle = .controllers, scale: Float = 1, elapsed: Float = 1 / 60
    ) {
        for hand in Hand.allCases {
            guard let holder = holders[hand] else { continue }
            if let tracked = hands[hand], style != .controllers, !tracked.joints.isEmpty {
                holder.isHidden = true
                visuals[hand]?.update(tracked, style: style, scale: scale, elapsed: elapsed)
                place(ray: rays[hand], pointer: pointers.first { $0.source == .hand(hand) })
                continue
            }
            if let tracked = hands[hand], let palm = GripPose.palms[hand] {
                // A palma desenhada cai sobre a palma de verdade, e o controle vai junto com ela.
                let turn = tracked.pose.orientation * palm.orientation.inverse
                holder.isHidden = false
                holder.simdScale = SIMD3(repeating: 1)
                holder.simdOrientation = turn
                holder.simdPosition = tracked.pose.position - turn.act(palm.position)
            } else {
                holder.isHidden = !showsResting
                holder.simdScale = SIMD3(repeating: 1.35)
                holder.simdEulerAngles = SIMD3(0.75, hand.side * 0.16, 0)
                holder.simdPosition = SIMD3(hand.side * 0.19, -0.24, -0.62)
            }
            hold(hand, holder: holder, tracked: hands[hand], input: hand == .left ? input.left : input.right, elapsed: elapsed)
            place(ray: rays[hand], pointer: pointers.first { $0.source == .hand(hand) })
        }
        for moving in parts {
            var hand = moving.hand == .left ? input.left : input.right
            // O gatilho acompanha a aproximação dos dedos antes de a pinça fechar.
            if let tracked = hands[moving.hand] { hand.trigger = max(hand.trigger, tracked.pinchStrength) }
            let offset = moving.part.offset(hand, hand: moving.hand)
            moving.node.simdPosition = moving.position + offset.translation
            moving.node.simdOrientation = moving.orientation * offset.rotation
        }
    }

    /// Fecha a mão de luva em volta do controle.
    private func hold(_ hand: Hand, holder: SCNNode, tracked: TrackedHand?, input: HandInput, elapsed: Float) {
        guard !holder.isHidden else {
            visuals[hand]?.hide()
            return
        }
        var input = input
        input.trigger = max(input.trigger, tracked?.pinchStrength ?? 0)
        // O modelo esquerdo é espelhado: para o polegar, esquerda e direita trocam.
        input.stick.x *= hand.side
        let goal = GripPose.thumb(input)
        var thumb = thumbs[hand] ?? goal
        thumb += (goal - thumb) * (1 - exp(-22 * elapsed))
        thumbs[hand] = thumb
        let joints = GripPose.joints(hand, input: input, thumb: thumb).map {
            holder.simdPosition + holder.simdOrientation.act($0 * holder.simdScale)
        }
        guard let pose = HandPose(joints: joints) else { return }
        var shown = tracked ?? TrackedHand(pose: pose)
        shown.pose = pose
        shown.joints = joints
        visuals[hand]?.update(shown, style: .controllers, scale: 1, elapsed: elapsed)
    }

    private func place(ray: SCNNode?, pointer: Pointer?) {
        guard let ray else { return }
        ray.isHidden = pointer == nil
        guard let pointer else { return }
        let start = pointer.origin + pointer.direction * 0.09
        ray.simdPosition = start + pointer.direction * 0.35
        ray.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: pointer.direction)
        ray.opacity = pointer.isDown || pointer.isGrabbing ? 1 : 0.55
        // O laser engrossa no clique.
        ray.simdScale = pointer.isDown ? SIMD3(1.9, 1, 1.9) : SIMD3(repeating: 1)
    }

    private static func makeRay(_ hand: Hand) -> SCNNode {
        let shape = SCNCone(topRadius: 0.0004, bottomRadius: 0.0022, height: 0.7)
        shape.radialSegmentCount = 10
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = HandColor.main(hand)
        material.writesToDepthBuffer = false
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.isHidden = true
        return node
    }
}
