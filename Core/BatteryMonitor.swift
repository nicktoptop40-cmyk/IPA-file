import Combine
import Observation
import UIKit

struct BatteryReading: Equatable {
    /// 0...100, ou nil quando o sistema não informa (por exemplo, no simulador).
    var percent: Int?
    var isCharging = false
    var isLowPowerMode = false

    init(percent: Int? = nil, isCharging: Bool = false, isLowPowerMode: Bool = false) {
        self.percent = percent
        self.isCharging = isCharging
        self.isLowPowerMode = isLowPowerMode
    }

    /// `level` segue o UIDevice: 0...1, ou -1 quando desconhecido.
    init(level: Float, state: UIDevice.BatteryState, isLowPowerMode: Bool) {
        self.init(
            percent: level < 0 ? nil : Int((min(level, 1) * 100).rounded()),
            isCharging: state == .charging || state == .full,
            isLowPowerMode: isLowPowerMode
        )
    }

    var label: String {
        percent.map { "\($0)%" } ?? "—"
    }

    var symbolName: String {
        if isCharging { return "battery.100percent.bolt" }
        guard let percent else { return "battery.0percent" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

@MainActor
@Observable
final class BatteryMonitor {
    private(set) var reading = BatteryReading()
    private(set) var thermalState = ProcessInfo.ThermalState.nominal
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

    func start() {
        guard subscriptions.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()

        let names: [Notification.Name] = [
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification,
            .NSProcessInfoPowerStateDidChange,
            ProcessInfo.thermalStateDidChangeNotification
        ]
        for name in names {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)
        }
    }

    private func refresh() {
        thermalState = ProcessInfo.processInfo.thermalState
        reading = BatteryReading(
            level: UIDevice.current.batteryLevel,
            state: UIDevice.current.batteryState,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }
}
