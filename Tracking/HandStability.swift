import Foundation
import simd

/// Aprende o comprimento dos ossos de quem usa e segura a forma da mão perto dele.
///
/// O modelo adivinha cada foto do zero, e os dedos "respiram" alguns milímetros mesmo parados. Osso não muda de
/// tamanho: puxar cada um a meio caminho da média tira esse tremor sem atrasar o movimento, que é de ângulo.
struct HandBones {
    /// Osso que liga cada articulação à anterior, do pulso para as pontas.
    static let parents = [0, 0, 1, 2, 3, 0, 5, 6, 7, 0, 9, 10, 11, 0, 13, 14, 15, 0, 17, 18, 19]
    static let strength: Float = 0.5
    /// Fotos da média inicial. Depois a média só acompanha devagar.
    static let learning: Float = 30

    private(set) var lengths = [Float](repeating: 0, count: 21)
    private var count: Float = 0

    mutating func steady(_ shape: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard shape.count == Self.parents.count else { return shape }
        count = min(count + 1, Self.learning)
        var result = shape
        for joint in 1..<shape.count {
            let parent = Self.parents[joint]
            let bone = shape[joint] - shape[parent]
            let length = simd_length(bone)
            guard length > 0.001 else {
                result[joint] = result[parent] + bone
                continue
            }
            lengths[joint] += (length - lengths[joint]) / count
            let goal = length + (lengths[joint] - length) * Self.strength
            result[joint] = result[parent] + bone * (goal / length)
        }
        // A origem continua no centro da mão, como o cálculo de distância espera.
        let drift = zip(shape, result).reduce(SIMD3<Float>.zero) { $0 + $1.0 - $1.1 } / Float(shape.count)
        return result.map { $0 + drift }
    }
}

/// Descarta a foto em que a mão "teleporta", como quando o modelo confunde um rosto ou um móvel com ela.
struct JumpGuard {
    /// Duas fotos seguidas no lugar novo provam que a mão está mesmo lá.
    static let patience = 2
    private var refused = 0

    /// `miss` é a distância, em metros, entre onde a mão deveria estar e onde a foto a mostra.
    mutating func accepts(miss: Float, elapsed: Float) -> Bool {
        // Um braço rápido passa de 4 m/s; acima de 5 é erro.
        if miss > 0.1 + 5 * elapsed, refused < Self.patience {
            refused += 1
            return false
        }
        refused = 0
        return true
    }
}

/// Foto curta congela a mão em movimento: borrada, ela some para o modelo. No escuro, volta à foto longa.
struct ExposureLimit: Equatable {
    /// 1/120 s também casa com a luz de 60 Hz, sem faixas na imagem.
    static let short = 1.0 / 120
    private(set) var isShort = true

    /// `gain` de 0 a 1: quanto do ISO máximo a câmera já usa. Devolve verdadeiro se o limite mudou.
    mutating func update(gain: Float) -> Bool {
        let next = isShort ? gain < 0.9 : gain < 0.3
        defer { isShort = next }
        return next != isShort
    }
}
