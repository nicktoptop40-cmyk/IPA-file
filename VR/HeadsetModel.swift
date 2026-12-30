import Foundation

/// Headsets conhecidos. Lentes, IPD e campo de visão vêm de anúncios de lojas e páginas dos fabricantes.
/// A distorção não é publicada: os coeficientes são uma estimativa para ajustar em "Calibrar lentes".
enum HeadsetModel: String, Codable, CaseIterable, Identifiable {
    case vrBox, shinecon, gearVR, custom

    var id: Self { self }

    var name: String {
        switch self {
        case .vrBox: "VR Box 2.0"
        case .shinecon: "VR Shinecon"
        case .gearVR: "Gear VR"
        case .custom: "Outro"
        }
    }

    var measures: String {
        switch self {
        case .vrBox: "Lente 42 mm, 70°, IPD 58 a 72 mm, celular de 4,7 a 6 pol."
        case .shinecon: "Lente 40 mm, 90 a 110°, IPD 60 a 70 mm, celular de 4,7 a 6 pol."
        case .gearVR: "101°, 207 x 121 x 99 mm, 345 g, distância entre lentes fixa"
        case .custom: "Suas medidas, definidas na calibração"
        }
    }

    var cameraNote: String {
        switch self {
        case .vrBox: "Para usar as mãos, deslize a tampa frontal e deixe a câmera do iPhone livre."
        case .shinecon: "Para usar as mãos, a câmera do iPhone precisa ficar livre. Alguns modelos têm a frente fechada."
        case .gearVR: "Feito para celulares Galaxy: o iPhone não encaixa no conector, e o touchpad não funciona com ele."
        case .custom: "Para usar as mãos, a câmera traseira do iPhone precisa ficar livre."
        }
    }

    /// Ponto de partida da calibração. Nil mantém os valores do usuário.
    var lens: LensSettings? {
        switch self {
        case .vrBox: LensSettings(separation: 64, fieldOfView: 70, k1: 0.18, k2: 0.08)
        case .shinecon: LensSettings(separation: 64, fieldOfView: 90, k1: 0.24, k2: 0.12)
        case .gearVR: LensSettings(separation: 62, fieldOfView: 101, k1: 0.28, k2: 0.16)
        case .custom: nil
        }
    }
}
