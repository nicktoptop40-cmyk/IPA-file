import simd

/// Mesmo layout de `LensUniforms` em Lens.metal.
struct LensUniforms: Equatable {
    var center = SIMD2<Float>(0.5, 0.5)
    var aspect: Float = 1
    var k1: Float = 0
    var k2: Float = 0
    var scale: Float = 1
}

/// Mesmo layout de `StreamUniforms` em Lens.metal.
struct StreamUniforms {
    var turn: simd_float3x3
    var view: SIMD2<Float>
    var frame: SIMD2<Float>
    var side: Float
}

enum Eye: CaseIterable {
    case left, right
}

enum LensGeometry {
    /// O iOS não informa a densidade física da tela. iPhones ficam perto de 160 pontos por polegada.
    static let pointsPerInch = 160.0

    /// Inverso da distorção do shader: acha o ponto da tela que mostra `source`, por Newton.
    static func undistort(_ source: SIMD2<Float>, k1: Float, k2: Float) -> SIMD2<Float> {
        let goal = simd_length(source) * 2
        guard goal > 0.0001, k1 != 0 || k2 != 0 else { return source }
        var radius = min(goal, 1.5)
        for _ in 0..<12 {
            let r2 = radius * radius
            let value = radius * (1 + k1 * r2 + k2 * r2 * r2) - goal
            let slope = max(1 + 3 * k1 * r2 + 5 * k2 * r2 * r2, 0.05)
            radius = max(radius - value / slope, 0)
        }
        return source * (radius / goal)
    }

    /// `screenWidth` é a largura da tela em pontos, com o aparelho em paisagem.
    static func uniforms(for eye: Eye, settings: LensSettings, screenWidth: Double, aspect: Double) -> LensUniforms {
        let halfWidth = max(screenWidth / pointsPerInch * 25.4 / 2, 1)
        let fromMiddle = min(settings.separation / 2 / halfWidth, 1)
        let x = eye == .left ? 1 - fromMiddle : fromMiddle
        return LensUniforms(
            center: SIMD2(Float(x + settings.horizontalOffset), Float(0.5 + settings.verticalOffset)),
            aspect: Float(aspect),
            k1: Float(settings.k1),
            k2: Float(settings.k2),
            scale: Float(max(settings.scale, 0.1))
        )
    }
}
