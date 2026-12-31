import SceneKit
import UIKit

/// Braço de dois ossos: acha o cotovelo para o pulso chegar ao alvo.
enum ArmSolver {
    /// `pole` é o lado para onde o cotovelo dobra. O braço estica se o alvo estiver longe.
    static func solve(
        shoulder: SIMD3<Float>, target: SIMD3<Float>, upper: Float, lower: Float, pole: SIMD3<Float>
    ) -> (elbow: SIMD3<Float>, stretch: Float) {
        let offset = target - shoulder
        let distance = max(simd_length(offset), 0.02)
        let direction = simd_length(offset) > 0.0001 ? offset / simd_length(offset) : SIMD3(0, -1, 0)
        let stretch = max(distance / ((upper + lower) * 0.999), 1)
        let a = upper * stretch
        let b = lower * stretch
        let reach = max(distance, abs(a - b) * 1.001)
        let cosine = min(max((a * a + reach * reach - b * b) / (2 * a * reach), -1), 1)
        var side = pole - direction * simd_dot(pole, direction)
        side = simd_length(side) > 0.001 ? simd_normalize(side) : SIMD3(1, 0, 0)
        return (shoulder + direction * (a * cosine) + side * (a * (1 - cosine * cosine).squareRoot()), stretch)
    }

    /// Menor giro de uma direção para outra, sem falhar quando são opostas.
    static func turn(from: SIMD3<Float>, to: SIMD3<Float>) -> simd_quatf {
        if simd_dot(from, to) < -0.9999 { return simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)) }
        return simd_quatf(from: from, to: to)
    }
}

/// Passada de gorila: uma mão apoia e puxa enquanto a outra vai para a frente.
struct GorillaGait {
    private(set) var phase: Float = 0

    /// Alvos das mãos em relação ao peito, com -Z para a frente. `ground` é a altura do chão.
    mutating func step(elapsed: Float, speed: Float, ground: Float, isAirborne: Bool) -> [(target: SIMD3<Float>, isPlanted: Bool)] {
        phase += min(speed, 6) / 1.7 * 2 * .pi * elapsed
        if phase > 2 * .pi { phase -= 2 * .pi }
        let effort = min(speed / 2.5, 1)
        return [Float(-1), 1].map { side in
            if isAirborne { return (SIMD3(side * 0.52, 0.02, -0.34), false) }
            var angle = phase + (side < 0 ? 0 : .pi)
            if angle > 2 * .pi { angle -= 2 * .pi }
            let isPlanted = angle < .pi
            let sweep = isPlanted ? angle / .pi : 2 - angle / .pi
            let rise = isPlanted ? 0 : sin(angle - .pi) * 0.3 * effort
            let forward = -0.16 + (-0.42 + sweep * 0.8) * effort
            return (SIMD3(side * 0.34, ground + 0.12 + rise, forward), isPlanted)
        }
    }
}

/// O modelo do gorila com braços que alcançam alvos.
@MainActor
final class GorillaAvatar {
    /// Do meio do peito aos olhos e ao chão, em pé.
    static let eyeHeight: Float = 0.41
    static let standHeight: Float = 0.42
    static let furColors = [
        UIColor(red: 0.42, green: 0.32, blue: 0.27, alpha: 1), UIColor(red: 0.90, green: 0.24, blue: 0.26, alpha: 1),
        UIColor(red: 0.25, green: 0.62, blue: 0.95, alpha: 1), UIColor(red: 0.98, green: 0.80, blue: 0.24, alpha: 1),
        UIColor(red: 0.42, green: 0.80, blue: 0.36, alpha: 1), UIColor(red: 0.70, green: 0.45, blue: 0.95, alpha: 1)
    ]

    private struct Arm {
        var upper: SCNNode
        var lower: SCNNode
        var hand: SCNNode
        var shoulder: SIMD3<Float>
        var upperRest: SIMD3<Float>
        var lowerRest: SIMD3<Float>
        var upperLength: Float
        var lowerLength: Float
        var side: Float
    }

    /// Origem no meio do peito, frente em -Z.
    let root = SCNNode()
    private let head: SCNNode
    private let torso: SCNNode
    private var arms: [Arm] = []
    private var furs: [(geometry: SCNGeometry, index: Int, material: SCNMaterial)] = []
    private var lava: SCNMaterial?
    private(set) var isInfected = false

    init(color: UIColor) {
        let model = SceneAssets.model("GorilaJogador")
        func pivot(_ name: String) -> SIMD3<Float> {
            model.childNode(withName: name, recursively: true)?.simdWorldPosition ?? .zero
        }
        func part(_ name: String) -> SCNNode {
            let node = SceneAssets.part(name, of: "GorilaJogador")
            node.simdPosition = pivot(name)
            return node
        }
        torso = part("Torso")
        head = part("Cabeca")
        root.addChildNode(torso)
        root.addChildNode(head)
        for (letter, side) in [("E", Float(-1)), ("D", 1)] {
            let shoulder = pivot("Braco" + letter)
            let elbow = pivot("Antebraco" + letter)
            let wrist = pivot("Mao" + letter)
            let arm = Arm(
                upper: part("Braco" + letter), lower: part("Antebraco" + letter), hand: part("Mao" + letter),
                shoulder: shoulder, upperRest: simd_normalize(elbow - shoulder), lowerRest: simd_normalize(wrist - elbow),
                upperLength: simd_distance(shoulder, elbow), lowerLength: simd_distance(elbow, wrist), side: side
            )
            for node in [arm.upper, arm.lower, arm.hand] { root.addChildNode(node) }
            arms.append(arm)
        }
        lava = model.childNode(withName: "AmostraLava", recursively: true).flatMap { Self.firstMaterial(in: $0) }
        lava?.lightingModel = .constant
        paint(color)
    }

    var armCount: Int { arms.count }
    var furCount: Int { furs.count }

    /// Só os braços: é o que o próprio jogador vê.
    func showOnlyArms() {
        head.isHidden = true
        torso.isHidden = true
    }

    func setInfected(_ value: Bool) {
        guard value != isInfected else { return }
        isInfected = value
        for fur in furs {
            fur.geometry.replaceMaterial(at: fur.index, with: value ? lava ?? fur.material : fur.material)
        }
    }

    /// `hands` são as posições dos pulsos no mundo; `gaze`, o giro da cabeça em relação ao corpo.
    func pose(position: SIMD3<Float>, orientation: simd_quatf, gaze: simd_quatf, hands: [(target: SIMD3<Float>, isPlanted: Bool)]) {
        root.simdPosition = position
        root.simdOrientation = orientation
        head.simdOrientation = gaze
        let toBody = orientation.inverse
        for (arm, hand) in zip(arms, hands) {
            let target = toBody.act(hand.target - position)
            let (elbow, stretch) = ArmSolver.solve(
                shoulder: arm.shoulder, target: target, upper: arm.upperLength, lower: arm.lowerLength,
                pole: SIMD3(arm.side * 0.7, 0.1, 0.8)
            )
            let upper = simd_normalize(elbow - arm.shoulder)
            let gap = target - elbow
            let lower = simd_length(gap) > 0.001 ? simd_normalize(gap) : SIMD3(0, -1, 0)
            arm.upper.simdOrientation = ArmSolver.turn(from: arm.upperRest, to: upper)
            arm.upper.simdScale = SIMD3(1, stretch, 1)
            arm.lower.simdPosition = elbow
            arm.lower.simdOrientation = ArmSolver.turn(from: arm.lowerRest, to: lower)
            arm.lower.simdScale = SIMD3(1, stretch, 1)
            arm.hand.simdPosition = target
            // Apoiada, a mão deita com os dedos para a frente.
            arm.hand.simdOrientation = hand.isPlanted
                ? simd_quatf(angle: 1.35, axis: SIMD3(1, 0, 0)) : ArmSolver.turn(from: arm.lowerRest, to: lower)
        }
    }

    private static func firstMaterial(in node: SCNNode) -> SCNMaterial? {
        if let material = node.geometry?.firstMaterial { return material }
        for child in node.childNodes {
            if let material = firstMaterial(in: child) { return material }
        }
        return nil
    }

    /// Cada gorila ganha materiais próprios, para mudar de cor sem afetar os outros.
    private func paint(_ color: UIColor) {
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.enumerated().map { index, source in
                guard let material = source.copy() as? SCNMaterial else { return source }
                let name = source.name ?? ""
                material.lightingModel = name.contains("Brilho") ? .constant : .lambert
                if name.contains("Pelo") {
                    material.multiply.contents = color
                    furs.append((geometry, index, material))
                }
                return material
            }
            node.geometry = geometry
        }
    }
}
