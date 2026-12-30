import Foundation
import Observation

/// Fonte única das preferências. Toda alteração é gravada em UserDefaults.
@MainActor
@Observable
final class SettingsStore {
    static let storageKey = "vrboxos.settings.v1"

    var settings: AppSettings {
        didSet {
            if settings != oldValue { save() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
        settings = stored.flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
    }

    func reset() {
        settings = AppSettings()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
