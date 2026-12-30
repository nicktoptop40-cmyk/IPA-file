import SceneKit

/// Os dois controles 3D dentro de uma cena, com peças que seguem os comandos.
/// Com o rastreamento de mãos eles ocupam o lugar das mãos. Sem ele, ficam em uma pose de repouso.
@MainActor
final class ControllerModels {
    private struct MovingPart {
        var hand: Hand
        var part: ControllerPart
        var node: SCNNode
        var position: SIMD3<Float>
        var orientation: simd_quatf
    }

    /// Centro da empunhadura no modelo e giro que alinha o cabo à palma fechada.
    private static let gripCenter = SIMD3<Float>(0, -0.032, 0.026)
    private static let gripTilt = simd_quatf(angle: 0.65, axis: SIMD3(1, 0, 0))

    let root = SCNNode()
    private var holders: [Hand: SCNNode] = [:]
    private var rays: [Hand: SCNNode] = [:]
    private var parts: [MovingPart] = []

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
        }
        update(ControllerInput())
    }

    var partCount: Int { parts.count }

    /// `showsResting` mantém na tela o controle cuja mão não está visível.
    func update(_ input: ControllerInput, hands: HandFrame = HandFrame(), pointers: [Pointer] = [], showsResting: Bool = true) {
        for hand in Hand.allCases {
            guard let holder = holders[hand] else { continue }
            if let tracked = hands[hand] {
                let turn = tracked.pose.orientation * Self.gripTilt
                let palm = tracked.pose.orientation.act(SIMD3(-hand.side * 0.022, 0, 0))
                holder.isHidden = false
                holder.simdScale = SIMD3(repeating: 1)
                holder.simdOrientation = turn
                holder.simdPosition = tracked.pose.position + palm - turn.act(Self.gripCenter)
            } else {
                holder.isHidden = !showsResting
                holder.simdScale = SIMD3(repeating: 1.35)
                holder.simdEulerAngles = SIMD3(0.75, hand.side * 0.16, 0)
                holder.simdPosition = SIMD3(hand.side * 0.19, -0.24, -0.62)
            }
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

    private func place(ray: SCNNode?, pointer: Pointer?) {
        guard let ray else { return }
        ray.isHidden = pointer == nil
        guard let pointer else { return }
        let start = pointer.origin + pointer.direction * 0.09
        ray.simdPosition = start + pointer.direction * 0.35
        ray.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: pointer.direction)
        ray.opacity = pointer.isDown ? 1 : 0.55
    }

    private static func makeRay(_ hand: Hand) -> SCNNode {
        let shape = SCNCone(topRadius: 0.0004, bottomRadius: 0.0022, height: 0.7)
        shape.radialSegmentCount = 10
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = hand == .left
            ? UIColor(red: 0.1, green: 0.85, blue: 1, alpha: 1) : UIColor(red: 0.68, green: 0.4, blue: 1, alpha: 1)
        material.writesToDepthBuffer = false
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.isHidden = true
        return node
    }
}
