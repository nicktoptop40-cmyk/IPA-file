import simd

/// Teste de orientação: olhar para uma sequência de alvos e segurar a mira.
struct OrientationTest {
    /// Direções dos alvos em graus (guinada, inclinação).
    static let directions: [SIMD2<Float>] = [
        SIMD2(0, 4), SIMD2(-28, 6), SIMD2(26, 14), SIMD2(-14, 26), SIMD2(40, 2), SIMD2(-44, 16), SIMD2(12, 30), SIMD2(0, 4)
    ]
    static let tolerance: Float = 4.5
    static let holdTime: Float = 0.6

    private(set) var index = 0
    private(set) var elapsed: Float = 0
    private(set) var held: Float = 0
    private(set) var errors: [Float] = []

    var isFinished: Bool { index >= Self.directions.count }

    var averageError: Float {
        errors.isEmpty ? 0 : errors.reduce(0, +) / Float(errors.count)
    }

    /// Vetor unitário do alvo atual.
    var target: SIMD3<Float>? {
        isFinished ? nil : Self.vector(Self.directions[index])
    }

    static func vector(_ degrees: SIMD2<Float>) -> SIMD3<Float> {
        let radians = degrees * (Float.pi / 180)
        return HeadMath.orientation(HeadAngles(yaw: radians.x, pitch: radians.y)).act(SIMD3(0, 0, -1))
    }

    /// Devolve true quando um alvo é concluído.
    mutating func update(elapsed step: Float, gaze: SIMD3<Float>) -> Bool {
        guard let target else { return false }
        elapsed += step
        let error = acos(min(max(simd_dot(simd_normalize(gaze), target), -1), 1)) * 180 / .pi
        guard error <= Self.tolerance else {
            held = 0
            return false
        }
        held += step
        guard held >= Self.holdTime else { return false }
        errors.append(error)
        held = 0
        index += 1
        return true
    }
}
