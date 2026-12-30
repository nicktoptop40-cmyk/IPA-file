import SwiftUI

/// Orçamento gráfico efetivo, resolvido a partir das preferências e do estado do aparelho.
struct RenderProfile: Equatable {
    var isAnimated: Bool
    var framesPerSecond: Double
    var particleCount: Int
    var gridRows: Int
    var glow: Double

    /// Cenas 3D: fração da resolução nativa, amostras de antisserrilhado e quadros por segundo.
    var sceneScale: Double
    var sceneSamples: Int
    var sceneFPS: Int

    static let standard = RenderProfile.resolve(
        settings: AppSettings(), isLowPowerMode: false, reduceMotion: false, maximumFPS: 60
    )

    static func resolve(
        settings: AppSettings,
        isLowPowerMode: Bool,
        reduceMotion: Bool,
        maximumFPS: Int,
        thermalState: ProcessInfo.ThermalState = .nominal
    ) -> RenderProfile {
        let isHot = thermalState == .serious || thermalState == .critical
        let isSaving = settings.powerSaving || isLowPowerMode
        let quality = isSaving || isHot ? GraphicsQuality.economy : settings.quality
        let budget: (fps: Int, particles: Int, rows: Int, scale: Double, samples: Int)
        switch quality {
        case .economy: budget = (20, 18, 8, 0.6, 1)
        case .balanced: budget = (30, 40, 12, 0.8, 4)
        case .ultra: budget = (60, 80, 16, 1, 4)
        }
        let limit = max(maximumFPS, 1)
        // Em VR, 30 fps causa desconforto: só cai para isso quando o aparelho está crítico.
        let sceneFPS = thermalState == .critical ? 30 : 60
        return RenderProfile(
            isAnimated: settings.backgroundAnimation && !reduceMotion && !isSaving,
            framesPerSecond: Double(min(budget.fps, limit)),
            particleCount: budget.particles,
            gridRows: budget.rows,
            glow: settings.glowIntensity * (isSaving ? 0.5 : 1),
            sceneScale: budget.scale,
            sceneSamples: budget.samples,
            sceneFPS: min(sceneFPS, limit)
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
