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

enum TrackingMode: String, Codable, CaseIterable, Identifiable {
    case threeDOF, sixDOF

    var id: Self { self }
    var label: String { self == .threeDOF ? "3DOF" : "6DOF" }
}

/// Como as mãos aparecem na cena.
enum HandStyle: String, Codable, CaseIterable, Identifiable {
    case controllers, silhouette, skeleton

    var id: Self { self }

    var label: String {
        switch self {
        case .silhouette: "Silhueta"
        case .skeleton: "Esqueleto"
        case .controllers: "Com controles"
        }
    }
}

/// O que envolve o usuário na Central VR e nos Apps.
enum EnvironmentKind: String, Codable, CaseIterable, Identifiable {
    case oasis, chalet, station, neonWhite, night, aurora, sunset, space, photo, passthrough

    var id: Self { self }

    var label: String {
        switch self {
        case .oasis: "Oásis"
        case .chalet: "Chalé na neve"
        case .station: "Estação orbital"
        case .neonWhite: "Neon White"
        case .night: "Noite"
        case .aurora: "Aurora"
        case .sunset: "Pôr do sol"
        case .space: "Espaço"
        case .photo: "Minha foto 360°"
        case .passthrough: "Mundo real"
        }
    }
}

/// Posição da barra dentro da área livre da tela: 0...1 em cada eixo.
struct BarPosition: Codable, Equatable {
    var x: Double
    var y: Double

    static let standard = BarPosition(x: 0.5, y: 0)
}

/// Direção da barra de sistema em volta do usuário no Modo VR, em graus.
struct SpatialBarDirection: Codable, Equatable {
    var yaw: Float
    var pitch: Float

    static let standard = SpatialBarDirection(yaw: 0, pitch: -24)
}

/// Ajustes ópticos do headset.
struct LensSettings: Codable, Equatable {
    /// Distância entre os centros das lentes, em milímetros.
    var separation = 64.0
    /// Campo de visão vertical de cada olho, em graus.
    var fieldOfView = 70.0
    var scale = 1.0
    var horizontalOffset = 0.0
    var verticalOffset = 0.0
    /// Coeficientes radiais da correção de distorção.
    var k1 = 0.18
    var k2 = 0.08

    static let vrBox = LensSettings()
    static let undistorted = LensSettings(k1: 0, k2: 0)
}

struct AppSettings: Codable, Equatable {
    var hasPC: Bool { !pcHost.isEmpty && pcCode.count == 8 }

    var uses24HourClock = true
    var quality = GraphicsQuality.balanced
    var backgroundAnimation = true
    var glowIntensity = 0.7
    var powerSaving = false
    var hapticsEnabled = true
    var barPosition = BarPosition.standard

    var trackingMode = TrackingMode.threeDOF
    var sensitivity = 1.0
    var smoothing = 0.25
    var driftCorrection = true

    var handTracking = true
    var handStyle = HandStyle.controllers
    /// A cor da mão mede o movimento entre as respostas do MediaPipe.
    var colorTracking = true
    /// Firmeza do filtro One Euro: 0 responde mais rápido, 1 treme menos.
    var handSmoothing = 0.5
    /// Tamanho da mão em relação à média do modelo.
    var handScale = 1.0
    var handPowerSaving = true
    var handCalibration = HandCalibration.standard
    var hasCalibratedHands = false
    var environment = EnvironmentKind.oasis
    /// Abertura ao entrar no Modo VR.
    var showsIntro = true
    /// Aumenta quando o app ganha cenários e mãos novos, para quem já usava também recebê-los uma vez.
    var sceneryVersion = AppSettings.currentScenery
    var showsTouchControls = true
    var gazeDwell = 1.5
    var soundEnabled = true
    var volume = 0.7
    var showsFPS = false
    var headset = HeadsetModel.vrBox
    var lens = LensSettings.vrBox
    var spatialBar = SpatialBarDirection.standard
    /// Endereço ou nome do PC com o driver do SteamVR, e o código dele.
    var pcHost = ""
    var pcCode = ""

    static let currentScenery = 1

    init() {}

    /// Campos ausentes ou inválidos assumem o padrão, para que novas versões leiam dados antigos.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, default fallback: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        func number(_ key: CodingKeys, default fallback: Double, in range: ClosedRange<Double>) -> Double {
            min(max(read(key, default: fallback), range.lowerBound), range.upperBound)
        }
        uses24HourClock = read(.uses24HourClock, default: true)
        quality = read(.quality, default: .balanced)
        backgroundAnimation = read(.backgroundAnimation, default: true)
        glowIntensity = number(.glowIntensity, default: 0.7, in: 0...1)
        powerSaving = read(.powerSaving, default: false)
        hapticsEnabled = read(.hapticsEnabled, default: true)
        barPosition = read(.barPosition, default: .standard)
        trackingMode = read(.trackingMode, default: .threeDOF)
        sensitivity = number(.sensitivity, default: 1, in: 0.5...2)
        smoothing = number(.smoothing, default: 0.25, in: 0...1)
        driftCorrection = read(.driftCorrection, default: true)
        handTracking = read(.handTracking, default: true)
        handStyle = read(.handStyle, default: .controllers)
        colorTracking = read(.colorTracking, default: true)
        showsIntro = read(.showsIntro, default: true)
        handSmoothing = number(.handSmoothing, default: 0.5, in: 0...1)
        handScale = number(.handScale, default: 1, in: 0.75...1.25)
        handPowerSaving = read(.handPowerSaving, default: true)
        handCalibration = read(.handCalibration, default: .standard)
        hasCalibratedHands = read(.hasCalibratedHands, default: false)
        environment = read(.environment, default: .oasis)
        headset = read(.headset, default: .vrBox)
        showsTouchControls = read(.showsTouchControls, default: true)
        gazeDwell = number(.gazeDwell, default: 1.5, in: 0.6...3)
        soundEnabled = read(.soundEnabled, default: true)
        volume = number(.volume, default: 0.7, in: 0...1)
        showsFPS = read(.showsFPS, default: false)
        lens = read(.lens, default: .vrBox)
        spatialBar = read(.spatialBar, default: .standard)
        pcHost = read(.pcHost, default: "")
        pcCode = read(.pcCode, default: "")
        // Só troca o que a pessoa nunca mudou.
        if read(.sceneryVersion, default: 0) < Self.currentScenery {
            if environment == .neonWhite { environment = .oasis }
            if handStyle == .silhouette { handStyle = .controllers }
        }
    }
}
