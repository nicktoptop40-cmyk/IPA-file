import Observation

/// Reúne os serviços que leem o estado real do aparelho.
@MainActor
@Observable
final class AppServices {
    let battery = BatteryMonitor()
    let network = NetworkMonitor()
    let controllers = ControllerHub()
    let tracker = HeadTracker()
    let hands = HandTracker()
    let pc = PCLink()
    let sound = SoundEngine()
    let capabilities = DeviceCapabilities.detect()

    var tracking: TrackingStatus { tracker.status }

    func start() {
        battery.start()
        network.start()
        controllers.start()
    }
}
