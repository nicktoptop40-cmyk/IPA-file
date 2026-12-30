import XCTest
@testable import VRBoxOS

final class CoreTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// 1º de janeiro de 2026, 15:05 UTC (quinta-feira).
    private let sample = Date(timeIntervalSince1970: 1_767_279_900)

    func testClockFormats() {
        XCTAssertEqual(ClockFormatter.time(sample, uses24Hour: true, timeZone: utc), "15:05")
        XCTAssertEqual(ClockFormatter.time(sample, uses24Hour: false, timeZone: utc), "3:05 PM")
        XCTAssertEqual(ClockFormatter.shortDate(sample, timeZone: utc), "01/01")
        XCTAssertEqual(ClockFormatter.longDate(sample, timeZone: utc), "quinta-feira, 1 de janeiro")
    }

    func testBatteryReading() {
        let charging = BatteryReading(level: 0.42, state: .charging, isLowPowerMode: false)
        XCTAssertEqual(charging.label, "42%")
        XCTAssertTrue(charging.isCharging)

        let unknown = BatteryReading(level: -1, state: .unknown, isLowPowerMode: false)
        XCTAssertNil(unknown.percent)
        XCTAssertEqual(unknown.label, "—")

        XCTAssertEqual(BatteryReading(percent: 5).symbolName, "battery.0percent")
        XCTAssertEqual(BatteryReading(percent: 50).symbolName, "battery.50percent")
        XCTAssertEqual(BatteryReading(percent: 100).symbolName, "battery.100percent")
    }

    func testPowerSavingLowersRenderBudget() {
        var settings = AppSettings()
        settings.quality = .ultra
        let full = RenderProfile.resolve(
            settings: settings, isLowPowerMode: false, reduceMotion: false, maximumFPS: 120
        )
        let saving = RenderProfile.resolve(
            settings: settings, isLowPowerMode: true, reduceMotion: false, maximumFPS: 120
        )
        XCTAssertTrue(full.isAnimated)
        XCTAssertEqual(full.framesPerSecond, 60)
        XCTAssertFalse(saving.isAnimated)
        XCTAssertLessThan(saving.particleCount, full.particleCount)
        XCTAssertLessThan(saving.glow, full.glow)
    }

    func testReduceMotionStopsAnimation() {
        let profile = RenderProfile.resolve(
            settings: AppSettings(), isLowPowerMode: false, reduceMotion: true, maximumFPS: 60
        )
        XCTAssertFalse(profile.isAnimated)
    }
}
