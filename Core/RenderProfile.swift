import SwiftUI

/// Orçamento gráfico efetivo, resolvido a partir das preferências e do estado do aparelho.
struct RenderProfile: Equatable {
    var isAnimated: Bool
    var framesPerSecond: Double
    var particleCount: Int
    var gridRows: Int
    var glow: Double

    static let standard = RenderProfile.resolve(
        settings: AppSettings(), isLowPowerMode: false, reduceMotion: false, maximumFPS: 60
    )

    static func resolve(
        settings: AppSettings,
        isLowPowerMode: Bool,
        reduceMotion: Bool,
        maximumFPS: Int
    ) -> RenderProfile {
        let isSaving = settings.powerSaving || isLowPowerMode
        let quality = isSaving ? GraphicsQuality.economy : settings.quality
        let budget: (fps: Int, particles: Int, rows: Int)
        switch quality {
        case .economy: budget = (20, 18, 8)
        case .balanced: budget = (30, 40, 12)
        case .ultra: budget = (60, 80, 16)
        }
        return RenderProfile(
            isAnimated: settings.backgroundAnimation && !reduceMotion && !isSaving,
            framesPerSecond: Double(min(budget.fps, max(maximumFPS, 1))),
            particleCount: budget.particles,
            gridRows: budget.rows,
            glow: settings.glowIntensity * (isSaving ? 0.5 : 1)
        )
    }
}

private struct RenderProfileKey: EnvironmentKey {
    static let defaultValue = RenderProfile.standard
}

extension EnvironmentValues {
    var renderProfile: RenderProfile {
        get { self[RenderProfileKey.self] }
        set { self[RenderProfileKey.self] = newValue }
    }
}
