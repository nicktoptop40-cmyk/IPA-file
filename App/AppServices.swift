import Observation

/// Reúne os serviços que leem o estado real do aparelho.
@MainActor
@Observable
final class AppServices {
    let battery = BatteryMonitor()
    let network = NetworkMonitor()
    let gamepads = GamepadMonitor()
    let capabilities = DeviceCapabilities.detect()

    /// O motor de rastreamento entra na Etapa 3. Até lá, o estado verdadeiro é "indisponível".
    private(set) var tracking: TrackingStatus = .unavailable

    func start() {
        battery.start()
        network.start()
        gamepads.start()
    }
}
