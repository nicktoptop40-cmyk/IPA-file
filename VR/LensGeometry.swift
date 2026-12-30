import simd

/// Mesmo layout de `LensUniforms` em Lens.metal.
struct LensUniforms: Equatable {
    var center = SIMD2<Float>(0.5, 0.5)
    var aspect: Float = 1
    var k1: Float = 0
    var k2: Float = 0
    var scale: Float = 1
}

enum Eye: CaseIterable {
    case left, right
}

enum LensGeometry {
    /// O iOS não informa a densidade física da tela. iPhones ficam perto de 160 pontos por polegada.
    static let pointsPerInch = 160.0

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
