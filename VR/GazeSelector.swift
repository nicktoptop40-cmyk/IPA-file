import simd

struct GazeTarget {
    var id: String
    var position: SIMD3<Float>
    /// Raio em metros da área que conta como "olhando para o alvo".
    var radius: Float
}

/// Escolhe o alvo sob o olhar e o ativa por permanência ou por botão.
struct GazeSelector {
    private(set) var current: String?
    /// 0...1 do tempo de permanência.
    private(set) var progress: Float = 0
    /// Depois de ativar, e ao entrar na cena, é preciso desviar o olhar para a permanência contar.
    private var isSpent = false
    private var hasStarted = false

    mutating func update(
        targets: [GazeTarget], eye: SIMD3<Float>, gaze: SIMD3<Float>, isSelecting: Bool,
        elapsed: Float, dwell: Float
    ) -> String? {
        let hit = Self.target(under: gaze, from: eye, in: targets)?.id
        if hit != current {
            current = hit
            progress = 0
            isSpent = !hasStarted
        }
        hasStarted = true
        guard let hit else { return nil }
        if !isSpent { progress = min(progress + elapsed / max(dwell, 0.1), 1) }
        guard progress >= 1 || isSelecting else { return nil }
        progress = 0
        isSpent = true
        return hit
    }

    static func target(under gaze: SIMD3<Float>, from eye: SIMD3<Float>, in targets: [GazeTarget]) -> GazeTarget? {
        var best: (target: GazeTarget, distance: Float)?
        for target in targets {
            let offset = target.position - eye
            let along = simd_dot(offset, gaze)
            guard along > 0 else { continue }
            let miss = simd_length(offset - gaze * along)
            if miss <= target.radius, miss < best?.distance ?? .infinity {
                best = (target, miss)
            }
        }
        return best?.target
    }
}
