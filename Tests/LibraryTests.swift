import AVFoundation
import XCTest
@testable import VRBoxOS

@MainActor
final class LibraryTests: XCTestCase {
    private func makeDefaults(_ name: String = #function) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testFavoritesHistoryAndScoresPersist() {
        let defaults = makeDefaults()
        let store = LibraryStore(defaults: defaults)
        store.toggleFavorite("game.runner")
        store.recordGame(.runner)
        store.recordGame(.space)
        store.recordGame(.runner)
        store.recordScore(120, for: .runner)
        store.recordScore(80, for: .runner)

        let reopened = LibraryStore(defaults: defaults)
        XCTAssertTrue(reopened.isFavorite("game.runner"))
        XCTAssertEqual(reopened.data.history.map(\.id), ["game.runner", "game.space"])
        XCTAssertEqual(reopened.bestScore(for: .runner), 120)
    }

    func testRemovingShortcutClearsItsTraces() throws {
        let store = LibraryStore(defaults: makeDefaults())
        let shortcut = try XCTUnwrap(AppShortcut.custom(name: "Site", address: "exemplo.com"))
        store.add(shortcut)
        store.toggleFavorite(LibraryStore.key(for: shortcut))
        store.recordApp(shortcut)
        store.remove(shortcut)
        XCTAssertEqual(store.data, LibraryData())
    }

    func testCustomShortcutValidation() {
        XCTAssertEqual(AppShortcut.custom(name: "A", address: "site.com")?.address, "https://site.com")
        XCTAssertEqual(AppShortcut.custom(name: "A", address: "jogo://abrir")?.address, "jogo://abrir")
        XCTAssertNil(AppShortcut.custom(name: "", address: "site.com"))
        XCTAssertNil(AppShortcut.custom(name: "A", address: "não é endereço"))
        XCTAssertNil(AppShortcut.custom(name: "A", address: "site"))
    }

    func testCatalogAddressesAndCoversAreValid() {
        for shortcut in AppShortcut.catalog {
            XCTAssertNotNil(shortcut.url, shortcut.name)
        }
        for game in ExperienceKind.allCases where game.category != nil {
            XCTAssertNotNil(SceneAssets.image(game.coverName, "jpg"), game.title)
        }
    }

    func testSoundsAreAudibleAndUnclipped() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        for effect in SoundEffect.allCases {
            let buffer = try XCTUnwrap(SoundEngine.synthesize(effect, format: format))
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
            let peak = samples.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.2)
            XCTAssertLessThanOrEqual(peak, 0.41)
        }
    }
}
