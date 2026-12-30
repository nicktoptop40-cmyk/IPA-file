import simd
import XCTest
@testable import VRBoxOS

final class GameTests: XCTestCase {
    private func started(seed: UInt64) -> RunnerGame {
        var game = RunnerGame(seed: seed)
        while game.phase == .countdown { _ = game.update(elapsed: 0.1, move: 0, jump: false) }
        return game
    }

    func testRunnerCountsDownThenRuns() {
        var game = RunnerGame(seed: 1)
        XCTAssertEqual(game.phase, .countdown)
        XCTAssertEqual(game.distance, 0)
        game = started(seed: 1)
        _ = game.update(elapsed: 0.1, move: 0, jump: false)
        XCTAssertGreaterThan(game.distance, 0)
    }

    func testRunnerStaysInsideThreeLanes() {
        var game = started(seed: 2)
        for _ in 0..<5 { _ = game.update(elapsed: 0.01, move: 1, jump: false) }
        XCTAssertEqual(game.lane, 1)
        for _ in 0..<9 { _ = game.update(elapsed: 0.01, move: -1, jump: false) }
        XCTAssertEqual(game.lane, -1)
    }

    func testRunnerJumpRisesAndLands() {
        var game = started(seed: 3)
        XCTAssertEqual(game.update(elapsed: 0.05, move: 0, jump: true), [.jumped])
        XCTAssertGreaterThan(game.height, 0)
        for _ in 0..<30 { _ = game.update(elapsed: 0.05, move: 0, jump: false) }
        XCTAssertEqual(game.height, 0)
    }

    func testEveryRowLeavesAFreeLane() {
        for seed in 0..<40 as Range<UInt64> {
            let obstacles = RunnerGame(seed: seed).items.filter { $0.kind != .crystal }
            for row in Dictionary(grouping: obstacles, by: \.distance).values {
                XCTAssertLessThan(Set(row.map(\.lane)).count, 3)
            }
        }
    }

    /// Um jogador que sempre vai para a faixa livre nunca bate: toda pista é vencível.
    func testTrackIsWinnable() {
        for seed in 0..<12 as Range<UInt64> {
            var game = started(seed: seed)
            for _ in 0..<3600 {
                let ahead = game.items.filter { $0.kind != .crystal && $0.distance > game.distance - 0.5 }
                let next = ahead.map(\.distance).min() ?? 0
                let blocked = Set(ahead.filter { $0.distance == next }.map(\.lane))
                let goal = [0, -1, 1].filter { !blocked.contains($0) }.min { abs($0 - game.lane) < abs($1 - game.lane) } ?? 0
                _ = game.update(elapsed: 1 / 60, move: (goal - game.lane).signum(), jump: false)
            }
            XCTAssertEqual(game.phase, .running, "semente \(seed), \(game.distance) m")
        }
    }

    func testIdlePlayerEventuallyCrashes() {
        var game = started(seed: 7)
        for _ in 0..<6000 { _ = game.update(elapsed: 1 / 60, move: 0, jump: false) }
        XCTAssertEqual(game.phase, .over)
    }

    func testFlightDiscoversPlanetWithoutEnteringIt() {
        var flight = SpaceFlight()
        let planet = SpaceFlight.planets[2]
        var found: Planet?
        for _ in 0..<1200 {
            let direction = simd_normalize(planet.position - flight.position)
            found = flight.update(elapsed: 1 / 60, direction: direction, throttle: 1) ?? found
        }
        XCTAssertEqual(found, planet)
        XCTAssertGreaterThanOrEqual(simd_distance(flight.position, planet.position), planet.radius)
    }

    func testFlightStaysInsideBorder() {
        var flight = SpaceFlight()
        for _ in 0..<3000 { _ = flight.update(elapsed: 1 / 60, direction: SIMD3(0, 1, 0), throttle: 1) }
        XCTAssertLessThanOrEqual(simd_length(flight.position), SpaceFlight.border + 1)
    }

    func testOrientationTestMeasuresError() {
        var test = OrientationTest()
        XCTAssertFalse(test.update(elapsed: 1, gaze: SIMD3(0, 0, 1)))
        XCTAssertEqual(test.index, 0)
        while let target = test.target { _ = test.update(elapsed: 0.1, gaze: target) }
        XCTAssertTrue(test.isFinished)
        XCTAssertLessThan(test.averageError, 0.1)
    }

    func testInputMergeKeepsStrongestSource() {
        var touch = ControllerInput()
        touch.left.stick = SIMD2(0.2, 0)
        touch.right.primary = true
        var pad = ControllerInput()
        pad.left.stick = SIMD2(0, -0.9)
        let merged = pad.merged(with: touch)
        XCTAssertEqual(merged.left.stick, SIMD2(0, -0.9))
        XCTAssertTrue(merged.isSelecting)
        XCTAssertEqual(merged.activeNames, ["A", "Analógico E"])
    }
}
