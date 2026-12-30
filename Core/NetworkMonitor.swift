import Network
import Observation

enum NetworkStatus: Equatable, Sendable {
    case checking, offline, wifi, cellular, other

    init(path: NWPath) {
        if path.status != .satisfied {
            self = .offline
        } else if path.usesInterfaceType(.wifi) {
            self = .wifi
        } else if path.usesInterfaceType(.cellular) {
            self = .cellular
        } else {
            self = .other
        }
    }

    var label: String {
        switch self {
        case .checking: "Verificando rede"
        case .offline: "Sem conexão"
        case .wifi: "Wi-Fi"
        case .cellular: "Rede celular"
        case .other: "Conectado"
        }
    }

    var symbolName: String {
        switch self {
        case .checking: "ellipsis"
        case .offline: "wifi.slash"
        case .wifi: "wifi"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .other: "network"
        }
    }
}

@MainActor
@Observable
final class NetworkMonitor {
    private(set) var status: NetworkStatus = .checking
    @ObservationIgnored private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let pathMonitor = NWPathMonitor()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let newStatus = NetworkStatus(path: path)
            Task { @MainActor [weak self] in
                self?.status = newStatus
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "vrboxos.network", qos: .utility))
        monitor = pathMonitor
    }
}
