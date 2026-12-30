import Foundation
import simd

enum HandJoint: CaseIterable {
    case wrist, thumbBase, thumbTip, indexBase, indexTip, middleBase, middleTip, ringBase, ringTip, littleBase, littleTip
}

/// Uma mão vista pela câmera. Cada ponto é a tangente do ângulo: X para a direita, Y para cima, raio (x, y, -1).
struct HandLandmarks {
    var points: [HandJoint: SIMD2<Float>]

    subscript(_ joint: HandJoint) -> SIMD2<Float>? { points[joint] }

    func distance(_ a: HandJoint, _ b: HandJoint) -> Float? {
        guard let first = points[a], let second = points[b] else { return nil }
        return simd_distance(first, second)
    }
}

/// Posição do centro da palma e giro da mão.
/// Eixos: -Z para os dedos, +Y do mínimo para o indicador, X para fora do plano da palma.
struct HandPose: Equatable {
    var position = SIMD3<Float>.zero
    var orientation = HeadMath.identity
}

/// Recupera a pose 3D da palma a partir dos pontos 2D, por mínimos quadrados (Levenberg-Marquardt).
/// A escala vem das medidas de uma mão adulta média: mãos menores parecem um pouco mais distantes.
enum HandPoseSolver {
    static let palm: [(joint: HandJoint, point: SIMD3<Float>)] = [
        (.wrist, SIMD3(0, 0, 0.055)), (.thumbBase, SIMD3(0, 0.026, 0.028)),
        (.indexBase, SIMD3(0, 0.028, -0.037)), (.middleBase, SIMD3(0, 0.006, -0.040)),
        (.ringBase, SIMD3(0, -0.014, -0.033)), (.littleBase, SIMD3(0, -0.032, -0.023))
    ]
    /// Erro médio aceito, em tangente do ângulo.
    static let maximumError: Float = 0.045

    static func solve(_ hand: HandLandmarks, previous: HandPose?) -> HandPose? {
        let pairs = palm.compactMap { item in hand[item.joint].map { (item.point, $0) } }
        guard pairs.count >= 4,
              let wrist = hand[.wrist],
              let knuckle = hand[.middleBase] ?? hand[.ringBase] ?? hand[.indexBase] else { return nil }

        var starts: [HandPose] = []
        if let previous { starts.append(previous) }
        let length = max(simd_distance(wrist, knuckle), 0.02)
        let depth = min(max(0.095 / length, 0.12), 1.2)
        let middle = (wrist + knuckle) / 2
        let position = SIMD3(middle.x * depth, middle.y * depth, -depth)
        let fingers = simd_normalize(SIMD3(knuckle - wrist, 0))
        // O lado do polegar em relação aos dedos diz se vemos a palma ou o dorso.
        var side = SIMD3(-fingers.y, fingers.x, 0)
        if let index = hand[.indexBase], let little = hand[.littleBase],
           simd_dot(SIMD3(index - little, 0), side) < 0 {
            side = -side
        }
        let flat = simd_quatf(simd_float3x3(simd_cross(fingers, side), side, -fingers))
        for tilt in [0, 0.6, -0.6] as [Float] {
            starts.append(HandPose(position: position, orientation: flat * simd_quatf(angle: tilt, axis: SIMD3(0, 1, 0))))
            if tilt != 0 {
                starts.append(HandPose(position: position, orientation: flat * simd_quatf(angle: tilt, axis: SIMD3(0, 0, 1))))
            }
        }

        var best: (pose: HandPose, error: Float)?
        for (index, start) in starts.enumerated() {
            let result = refine(start, pairs: pairs)
            // Duas inclinações explicam quase os mesmos pontos: a continuidade desempata.
            let bias: Float = previous != nil && index > 0 ? 1.35 : 1
            if result.error * bias < best?.error ?? .infinity { best = (result.pose, result.error * bias) }
        }
        guard let best, best.error < maximumError, best.pose.position.z < -0.08 else { return nil }
        return best.pose
    }

    static func project(_ point: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(point.x, point.y) / max(-point.z, 0.01)
    }

    private static func error(_ pose: HandPose, _ pairs: [(SIMD3<Float>, SIMD2<Float>)]) -> Float {
        let sum = pairs.reduce(Float(0)) { total, pair in
            total + simd_length_squared(project(pose.orientation.act(pair.0) + pose.position) - pair.1)
        }
        return (sum / Float(pairs.count)).squareRoot()
    }

    private static func refine(
        _ start: HandPose, pairs: [(SIMD3<Float>, SIMD2<Float>)]
    ) -> (pose: HandPose, error: Float) {
        var pose = start
        var current = error(pose, pairs)
        var damping: Float = 0.001
        for _ in 0..<14 {
            var normal = [[Float]](repeating: [Float](repeating: 0, count: 6), count: 6)
            var gradient = [Float](repeating: 0, count: 6)
            for (model, seen) in pairs {
                let arm = pose.orientation.act(model)
                let point = arm + pose.position
                let depth = max(-point.z, 0.01)
                let residual = seen - project(point)
                // Derivadas da projeção em relação a x, y e z.
                let rowX = SIMD3<Float>(1 / depth, 0, point.x / (depth * depth))
                let rowY = SIMD3<Float>(0, 1 / depth, point.y / (depth * depth))
                for (row, value) in [(rowX, residual.x), (rowY, residual.y)] {
                    let turn = simd_cross(arm, row)
                    let line = [turn.x, turn.y, turn.z, row.x, row.y, row.z]
                    for i in 0..<6 {
                        gradient[i] += line[i] * value
                        for j in 0..<6 { normal[i][j] += line[i] * line[j] }
                    }
                }
            }
            for i in 0..<6 { normal[i][i] += damping * (normal[i][i] + 0.0001) }
            guard let step = solveLinear(normal, gradient) else { break }
            let turn = SIMD3(step[0], step[1], step[2])
            let angle = simd_length(turn)
            var next = pose
            if angle > 0.000001 {
                next.orientation = simd_normalize(simd_quatf(angle: min(angle, 0.8), axis: turn / angle) * pose.orientation)
            }
            next.position += SIMD3(step[3], step[4], step[5])
            next.position.z = min(next.position.z, -0.05)
            let value = error(next, pairs)
            if value < current {
                let gain = current - value
                pose = next
                current = value
                damping = max(damping * 0.3, 0.0000001)
                if gain < 0.000001 { break }
            } else {
                damping *= 8
            }
        }
        return (pose, current)
    }

    /// Eliminação de Gauss com pivô.
    private static func solveLinear(_ matrix: [[Float]], _ vector: [Float]) -> [Float]? {
        var a = matrix
        var b = vector
        let count = b.count
        for column in 0..<count {
            guard let pivot = (column..<count).max(by: { abs(a[$0][column]) < abs(a[$1][column]) }),
                  abs(a[pivot][column]) > 0.000000001 else { return nil }
            a.swapAt(column, pivot)
            b.swapAt(column, pivot)
            for row in (column + 1)..<count {
                let factor = a[row][column] / a[column][column]
                for k in column..<count { a[row][k] -= factor * a[column][k] }
                b[row] -= factor * b[column]
            }
        }
        var x = [Float](repeating: 0, count: count)
        for row in stride(from: count - 1, through: 0, by: -1) {
            var sum = b[row]
            for k in (row + 1)..<count { sum -= a[row][k] * x[k] }
            x[row] = sum / a[row][row]
        }
        return x
    }
}

/// Reconhece pinça e punho com histerese, para o clique não piscar no limite.
struct HandGestures: Equatable {
    static let pinchClose: Float = 0.026
    static let pinchOpen: Float = 0.043

    private(set) var isPinching = false
    private(set) var isFist = false
    /// 0 com os dedos afastados, 1 com eles encostados.
    private(set) var pinchStrength: Float = 0
    private var closedFrames = 0

    /// `depth` é a distância da mão em metros, usada para converter ângulo em medida real.
    mutating func update(_ hand: HandLandmarks, depth: Float) {
        updateFist(hand)
        guard let gap = hand.distance(.thumbTip, .indexTip).map({ $0 * depth }) else { return }
        pinchStrength = min(max((0.075 - gap) / 0.05, 0), 1)
        if isPinching {
            if gap > Self.pinchOpen { isPinching = false }
        } else if gap < Self.pinchClose, !isFist {
            // Dois quadros seguidos evitam o clique por um ponto mal detectado.
            closedFrames += 1
            if closedFrames >= 2 { isPinching = true }
        } else {
            closedFrames = 0
        }
        if isPinching { closedFrames = 0 }
    }

    private mutating func updateFist(_ hand: HandLandmarks) {
        guard let palm = hand.distance(.wrist, .middleBase), palm > 0.01 else { return }
        let reaches = [HandJoint.indexTip, .middleTip, .ringTip, .littleTip].compactMap { hand.distance(.wrist, $0) }
        guard reaches.count >= 3 else { return }
        let reach = (reaches.max() ?? 0) / palm
        isFist = isFist ? reach < 1.45 : reach < 1.2
    }
}

/// Filtro One Euro: firme com a mão parada, rápido com ela em movimento.
struct HandFilter {
    private(set) var pose: HandPose?
    private var speed = SIMD3<Float>.zero

    mutating func add(_ value: HandPose, elapsed: Float) -> HandPose {
        guard let last = pose, elapsed > 0.0001, elapsed < 0.4 else {
            pose = value
            speed = .zero
            return value
        }
        let raw = (value.position - last.position) / elapsed
        speed += (raw - speed) * Self.weight(cutoff: 1.5, elapsed: elapsed)
        let move = Self.weight(cutoff: 1.6 + 9 * simd_length(speed), elapsed: elapsed)
        let angle = abs((last.orientation.inverse * value.orientation).angle)
        let turnSpeed = min(angle, 2 * .pi - angle) / elapsed
        let turn = Self.weight(cutoff: 1.4 + 1.1 * turnSpeed, elapsed: elapsed)
        let result = HandPose(
            position: last.position + (value.position - last.position) * move,
            orientation: simd_slerp(last.orientation, value.orientation, turn)
        )
        pose = result
        return result
    }

    /// Antecipa o atraso da câmera, com limite para não ultrapassar a mão.
    func predicted(after time: Float) -> HandPose? {
        guard var result = pose else { return nil }
        var lead = speed * min(time, 0.06)
        let length = simd_length(lead)
        if length > 0.05 { lead *= 0.05 / length }
        result.position += lead
        return result
    }

    private static func weight(cutoff: Float, elapsed: Float) -> Float {
        1 - exp(-2 * .pi * cutoff * elapsed)
    }
}
