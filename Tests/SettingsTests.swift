import XCTest
@testable import VRBoxOS

@MainActor
final class SettingsTests: XCTestCase {
    private func makeDefaults(_ name: String = #function) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testChangesSurviveRelaunch() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        store.settings.quality = .ultra
        store.settings.barPosition = BarPosition(x: 0.2, y: 0.8)

        let relaunched = SettingsStore(defaults: defaults)
        XCTAssertEqual(relaunched.settings, store.settings)
        XCTAssertEqual(relaunched.settings.quality, .ultra)
    }

    func testResetIsPersisted() {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults)
        store.settings.powerSaving = true
        store.reset()
        XCTAssertEqual(SettingsStore(defaults: defaults).settings, AppSettings())
    }

    func testCorruptedDataFallsBackToDefaults() {
        let defaults = makeDefaults()
        defaults.set(Data("lixo".utf8), forKey: SettingsStore.storageKey)
        XCTAssertEqual(SettingsStore(defaults: defaults).settings, AppSettings())
    }

    func testMissingAndInvalidFieldsUseDefaults() throws {
        let json = Data(#"{"quality":"inexistente","glowIntensity":9,"powerSaving":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertEqual(settings.quality, .balanced)
        XCTAssertEqual(settings.glowIntensity, 1)
        XCTAssertTrue(settings.powerSaving)
        XCTAssertTrue(settings.uses24HourClock)
    }
}
