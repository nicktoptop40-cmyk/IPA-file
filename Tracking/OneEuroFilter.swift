import Foundation
import simd

/// Filtro One Euro (Casiez, Roussel e Vogel, 2012): firme com a mão parada, rápido com ela em movimento.
struct OneEuroFilter {
    struct Tuning: Equatable {
        /// Hertz com a mão parada. Menor: menos tremor e mais atraso.
        var minimumCutoff: Float
        /// Quanto a velocidade abre o filtro. Maior: menos atraso em gestos rápidos.
        var beta: Float
        var derivativeCutoff: Float = 1
    }

    var tuning: Tuning
    private(set) var value: SIMD3<Float>?
    private(set) var speed = SIMD3<Float>.zero

    init(_ tuning: Tuning) {
        self.tuning = tuning
    }

    /// `elapsed` é o tempo real entre fotos, que varia com a carga do aparelho.
    mutating func add(_ sample: SIMD3<Float>, elapsed: Float) -> SIMD3<Float> {
        guard let last = value, elapsed > 0.0001, elapsed < 0.4 else {
            value = sample
            speed = .zero
            return sample
        }
        speed += ((sample - last) / elapsed - speed) * Self.weight(cutoff: tuning.derivativeCutoff, elapsed: elapsed)
        let cutoff = tuning.minimumCutoff + tuning.beta * simd_length(speed)
        let result = last + (sample - last) * Self.weight(cutoff: cutoff, elapsed: elapsed)
        value = result
        return result
    }

    static func weight(cutoff: Float, elapsed: Float) -> Float {
        let tau = 1 / (2 * .pi * max(cutoff, 0.001))
        return 1 / (1 + tau / elapsed)
    }
}

/// Um filtro por articulação, no espaço do corpo: girar a cabeça não conta como movimento da mão.
struct HandFilter {
    private var joints: [OneEuroFilter]
    /// A distância até a câmera treme bem mais que os outros eixos, então tem um filtro próprio antes.
    private var depth: OneEuroFilter

    /// `smoothing` de 0 (ágil) a 1 (muito firme).
    init(smoothing: Float = 0.5) {
        let cutoff = 3 * pow(0.2, min(max(smoothing, 0), 1))
        joints = [OneEuroFilter](repeating: OneEuroFilter(.init(minimumCutoff: cutoff, beta: 14)), count: HandJoint.allCases.count)
        depth = OneEuroFilter(.init(minimumCutoff: cutoff * 0.6, beta: 5))
    }

    mutating func add(depth value: Float, elapsed: Float) -> Float {
        depth.add(SIMD3(value, 0, 0), elapsed: elapsed).x
    }

    mutating func add(_ points: [SIMD3<Float>], elapsed: Float) {
        guard points.count == joints.count else { return }
        for index in joints.indices { _ = joints[index].add(points[index], elapsed: elapsed) }
    }

    /// Velocidade média da mão, em metros por segundo.
    var speed: SIMD3<Float> {
        joints.reduce(SIMD3<Float>.zero) { $0 + $1.speed } / Float(joints.count)
    }

    /// Articulações filtradas, adiantadas para compensar o atraso da câmera sem ultrapassar a mão.
    func predicted(after time: Float) -> [SIMD3<Float>]? {
        let points = joints.compactMap(\.value)
        guard points.count == joints.count else { return nil }
        var lead = speed * min(max(time, 0), 0.06)
        let length = simd_length(lead)
        if length > 0.05 { lead *= 0.05 / length }
        return points.map { $0 + lead }
    }
}
