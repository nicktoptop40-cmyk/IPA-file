/// Estado do rastreamento em uso agora, exibido na barra de sistema.
enum TrackingStatus: Equatable {
    case active3DOF, active6DOF, unavailable

    var label: String {
        switch self {
        case .active3DOF: "3DOF ativo"
        case .active6DOF: "6DOF ativo"
        case .unavailable: "Rastreamento indisponível"
        }
    }

    var symbolName: String {
        switch self {
        case .active3DOF: "gyroscope"
        case .active6DOF: "move.3d"
        case .unavailable: "location.slash"
        }
    }
}
