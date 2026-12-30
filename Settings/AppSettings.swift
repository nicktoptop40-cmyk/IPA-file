import Foundation

enum GraphicsQuality: String, Codable, CaseIterable, Identifiable {
    case economy, balanced, ultra

    var id: Self { self }

    var label: String {
        switch self {
        case .economy: "Leve"
        case .balanced: "Equilibrada"
        case .ultra: "Ultra"
        }
    }
}

/// Posição da barra dentro da área livre da tela: 0...1 em cada eixo.
struct BarPosition: Codable, Equatable {
    var x: Double
    var y: Double

    static let standard = BarPosition(x: 0.5, y: 0)
}

struct AppSettings: Codable, Equatable {
    var uses24HourClock = true
    var quality = GraphicsQuality.balanced
    var backgroundAnimation = true
    var glowIntensity = 0.7
    var powerSaving = false
    var hapticsEnabled = true
    var barPosition = BarPosition.standard

    init() {}

    /// Campos ausentes ou inválidos assumem o padrão, para que novas versões leiam dados antigos.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, default fallback: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        uses24HourClock = read(.uses24HourClock, default: true)
        quality = read(.quality, default: .balanced)
        backgroundAnimation = read(.backgroundAnimation, default: true)
        glowIntensity = min(max(read(.glowIntensity, default: 0.7), 0), 1)
        powerSaving = read(.powerSaving, default: false)
        hapticsEnabled = read(.hapticsEnabled, default: true)
        barPosition = read(.barPosition, default: .standard)
    }
}
