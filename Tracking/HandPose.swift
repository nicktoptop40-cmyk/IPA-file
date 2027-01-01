import Foundation
import simd

/// As 21 articulações do MediaPipe, na mesma ordem do modelo.
enum HandJoint: Int, CaseIterable {
    case wrist
    case thumbCMC, thumbMCP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

extension Array where Element == SIMD3<Float> {
    subscript(_ joint: HandJoint) -> SIMD3<Float> { self[joint.rawValue] }

    func distance(_ a: HandJoint, _ b: HandJoint) -> Float { simd_distance(self[a], self[b]) }
}

/// Uma mão vista pela câmera, no referencial da cabeça: X para a direita, Y para cima, -Z para a frente.
struct HandLandmarks {
    /// Tangente do ângulo de cada ponto: o raio dele é (x, y, -1).
    var image: [SIMD2<Float>]
    /// Forma da mão em metros, com origem no centro dela.
    var world: [SIMD3<Float>]
    /// Lado indicado pelo modelo e a certeza dele.
    var label: Hand
    var score: Float
}

/// Posição do centro da palma e giro da mão.
/// Eixos: -Z para os dedos, +Y do mínimo para o indicador, X para fora do plano da palma.
struct HandPose: Equatable {
    var position = SIMD3<Float>.zero
    var orientation = HeadMath.identity

    init(position: SIMD3<Float> = .zero, orientation: simd_quatf = HeadMath.identity) {
        self.position = position
        self.orientation = orientation
    }

    init?(joints: [SIMD3<Float>]) {
        guard joints.count == HandJoint.allCases.count else { return nil }
        let fingers = joints[.middleMCP] - joints[.wrist]
        guard simd_length(fingers) > 0.01 else { return nil }
        let back = -simd_normalize(fingers)
        let across = joints[.indexMCP] - joints[.littleMCP]
        let side = across - back * simd_dot(across, back)
        guard simd_length(side) > 0.005 else { return nil }
        let up = simd_normalize(side)
        position = (joints[.wrist] + joints[.middleMCP]) / 2
        orientation = simd_quatf(simd_float3x3(simd_cross(up, back), up, back))
    }
}

/// Junta os pontos da imagem com a forma em metros para saber onde a mão está.
enum HandGeometry {
    static let range: ClosedRange<Float> = 0.08...1.6

    /// Distância do centro da mão até a câmera, por mínimos quadrados em solução direta.
    /// Procura a translação que faz a forma em metros cair sobre os 21 pontos da imagem.
    static func depth(of hand: HandLandmarks) -> Float? {
        guard hand.image.count == HandJoint.allCases.count, hand.world.count == hand.image.count else { return nil }
        let goals = zip(hand.image, hand.world).map { seen, shape in -(SIMD2(shape.x, shape.y) + seen * shape.z) }
        let count = Float(goals.count)
        let seenMiddle = hand.image.reduce(.zero, +) / count
        let goalMiddle = goals.reduce(.zero, +) / count
        var top: Float = 0
        var bottom: Float = 0
        for (seen, goal) in zip(hand.image, goals) {
            top += simd_dot(seen - seenMiddle, goal - goalMiddle)
            bottom += simd_length_squared(seen - seenMiddle)
        }
        guard bottom > 0.000001 else { return nil }
        let depth = -top / bottom
        return range.contains(depth) ? depth : nil
    }

    /// Articulações em 3D. Cada uma fica exatamente sobre o ponto visto na imagem.
    /// `scale` corrige mãos maiores ou menores que a média do modelo.
    static func joints(_ hand: HandLandmarks, depth: Float, scale: Float = 1) -> [SIMD3<Float>] {
        zip(hand.image, hand.world).map { seen, shape in
            let distance = max((depth - shape.z) * scale, 0.05)
            return SIMD3(seen.x * distance, seen.y * distance, -distance)
        }
    }
}

/// Decide qual mão é qual sem trocar de lado quando o modelo hesita por alguns quadros.
struct HandSides {
    private var last: [Hand: SIMD2<Float>] = [:]
    private var doubts: [Hand: Int] = [:]

    mutating func assign(_ found: [HandLandmarks]) -> [Hand: HandLandmarks] {
        let hands = Array(found.filter { !$0.image.isEmpty }.prefix(2))
        var result: [Hand: HandLandmarks] = [:]
        if hands.count == 2 {
            let straight = cost(hands[0], .left) + cost(hands[1], .right)
            let crossed = cost(hands[0], .right) + cost(hands[1], .left)
            result = straight <= crossed ? [.left: hands[0], .right: hands[1]] : [.left: hands[1], .right: hands[0]]
        } else if let hand = hands.first {
            result = cost(hand, .left) < cost(hand, .right) ? [.left: hand] : [.right: hand]
        }
        for side in Hand.allCases {
            last[side] = result[side]?.image[0]
            let isDoubtful = result[side].map { $0.label != side } ?? false
            doubts[side] = isDoubtful ? (doubts[side] ?? 0) + 1 : 0
        }
        return result
    }

    /// Mudar de lugar custa, e discordar do modelo custa cada vez mais.
    private func cost(_ hand: HandLandmarks, _ side: Hand) -> Float {
        let travel = last[side].map { min(simd_distance($0, hand.image[0]), 0.4) } ?? 0.1
        guard hand.label != side else { return travel }
        // Sem histórico nenhum, vale o que o modelo diz.
        let doubt = last.isEmpty ? 1 : 0.06 + 0.012 * Float(doubts[side] ?? 0)
        return travel + doubt * hand.score
    }
}
