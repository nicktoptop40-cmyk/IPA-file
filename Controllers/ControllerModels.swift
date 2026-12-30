import SceneKit

/// Os dois controles 3D dentro de uma cena, com peças que seguem os comandos.
/// A posição é uma pose de repouso presa ao corpo: não há dado de rastreamento espacial.
@MainActor
final class ControllerModels {
    private struct MovingPart {
        var hand: Hand
        var part: ControllerPart
        var node: SCNNode
        var position: SIMD3<Float>
        var orientation: simd_quatf
    }

    let root = SCNNode()
    private var parts: [MovingPart] = []

    init() {
        root.simdPosition = SIMD3(0, -0.24, -0.62)
        for hand in Hand.allCases {
            let model = SceneAssets.model(hand.modelName)
            model.simdPosition = SIMD3(hand.side * 0.19, 0, 0)
            model.simdEulerAngles = SIMD3(0.75, hand.side * 0.16, 0)
            model.simdScale = SIMD3(repeating: 1.35)
            root.addChildNode(model)
            for part in ControllerPart.allCases {
                guard let node = model.childNode(withName: part.nodeName(hand), recursively: true) else { continue }
                parts.append(MovingPart(
                    hand: hand, part: part, node: node,
                    position: node.simdPosition, orientation: node.simdOrientation
                ))
            }
        }
    }

    var partCount: Int { parts.count }

    func update(_ input: ControllerInput) {
        for moving in parts {
            let hand = moving.hand == .left ? input.left : input.right
            let offset = moving.part.offset(hand, hand: moving.hand)
            moving.node.simdPosition = moving.position + offset.translation
            moving.node.simdOrientation = moving.orientation * offset.rotation
        }
    }
}
