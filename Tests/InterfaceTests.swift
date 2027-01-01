import SwiftUI
import XCTest
@testable import VRBoxOS

@MainActor
final class InterfaceTests: XCTestCase {
    private let container = CGSize(width: 800, height: 400)
    private let bar = CGSize(width: 560, height: 52)

    func testBarPositionRoundTrip() {
        let saved = BarPosition(x: 0.25, y: 0.75)
        let center = FloatingBarLayout.center(for: saved, container: container, bar: bar)
        let restored = FloatingBarLayout.position(
            for: center, container: container, bar: bar, current: .standard
        )
        XCTAssertEqual(restored.x, saved.x, accuracy: 0.0001)
        XCTAssertEqual(restored.y, saved.y, accuracy: 0.0001)
    }

    func testBarNeverLeavesScreen() {
        let position = FloatingBarLayout.position(
            for: CGPoint(x: -500, y: 9000), container: container, bar: bar, current: .standard
        )
        XCTAssertEqual(position, BarPosition(x: 0, y: 1))
    }

    func testBarKeepsAxisWithoutFreeSpace() {
        let narrow = CGSize(width: 390, height: 800)
        let fullWidth = CGSize(width: 374, height: 52)
        let position = FloatingBarLayout.position(
            for: CGPoint(x: 0, y: 400), container: narrow, bar: fullWidth, current: .standard
        )
        XCTAssertEqual(position.x, 0.5)
    }

    func testRouterOpensEverySection() {
        let router = AppRouter()
        XCTAssertEqual(router.section, .home)
        for section in AppSection.allCases {
            router.open(section)
            XCTAssertEqual(router.section, section)
        }
    }

    func testEverySymbolExists() {
        let batteries = [0, 25, 50, 75, 100].map { BatteryReading(percent: $0).symbolName }
        let networks: [NetworkStatus] = [.checking, .offline, .wifi, .cellular, .other]
        let trackings: [TrackingStatus] = [.active3DOF, .active6DOF, .unavailable]
        let names = ExperienceKind.allCases.map(\.symbolName) + AppSection.allCases.map(\.symbolName) + batteries + AppShortcut.catalog.map(\.symbolName)
            + networks.map(\.symbolName) + trackings.map(\.symbolName)
            + [BatteryReading(percent: 50, isCharging: true).symbolName]
            + ["iphone", "scope", "circle.grid.cross", "figure.seated.side", "rectangle.split.2x1",
               "rectangle.split.2x1.fill", "circle.dashed", "speaker.wave.2", "arrow.counterclockwise",
               "eyeglasses", "macwindow", "desktopcomputer", "questionmark.circle", "hand.pinch", "hand.draw", "hand.point.up.left", "hand.raised.fill",
               "hand.raised.fingers.spread.fill", "arrow.left.and.right", "square.grid.2x2", "mountain.2.fill", "camera.viewfinder",
               "pin.fill", "pin.slash", "xmark", "chevron.left", "chevron.right", "photo",
               "arrow.up.left.and.arrow.down.right", "arrow.up.forward.app", "arrow.down.circle", "keyboard", "shift",
               "delete.left", "rectangle.portrait.and.arrow.right", "exclamationmark.triangle.fill"]
        for name in names {
            XCTAssertNotNil(UIImage(systemName: name), "Símbolo inexistente: \(name)")
        }
    }

    func testEverySectionRenders() {
        for section in AppSection.allCases {
            let router = AppRouter()
            router.open(section)
            let view = RootView()
                .environment(AppServices())
                .environment(SettingsStore(defaults: UserDefaults(suiteName: "render-tests")!))
                .environment(LibraryStore(defaults: UserDefaults(suiteName: "render-tests")!))
                .environment(router)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = UIHostingController(rootView: view)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            XCTAssertFalse(window.rootViewController!.view.bounds.isEmpty)
        }
    }
}
