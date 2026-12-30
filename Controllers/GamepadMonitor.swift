import Combine
import GameController
import Observation

/// Controles Bluetooth que o iOS reconhece pelo framework GameController.
/// Isto informa botões e eixos, nunca a posição do controle no espaço.
@MainActor
@Observable
final class GamepadMonitor {
    private(set) var names: [String] = []
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

    func start() {
        guard subscriptions.isEmpty else { return }
        refresh()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)
        }
    }

    private func refresh() {
        names = GCController.controllers().map { $0.vendorName ?? "Controle Bluetooth" }
    }
}
