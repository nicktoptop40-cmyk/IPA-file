import simd
import XCTest
@testable import VRBoxOS

@MainActor
final class ColorTrackerTests: XCTestCase {
    private let width = 160
    private let height = 90
    private let skin = ImageGrid.bin(cb: 108, cr: 152)
    private let wall = ImageGrid.bin(cb: 128, cr: 126)

    /// Mão aberta em pé, com os dedos para cima, em células da grade.
    private func hand(at middle: SIMD2<Float>) -> [SIMD2<Float>] {
        let joints = SampleHand.world()
        let center = joints.reduce(SIMD3<Float>.zero, +) / Float(joints.count)
        return joints.map { joint in
            let offset = joint - center
            return middle + SIMD2(offset.x, -offset.y) * 190
        }
    }

    private func unit(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] { points.map { $0 / SIMD2(Float(width), Float(height)) } }

    /// Parede com textura e a mão por cima, com sombreado próprio. `middle` nulo tira a mão.
    private func grid(_ middle: SIMD2<Float>?, time: TimeInterval) -> ImageGrid {
        var luma = [Float](repeating: 0, count: width * height)
        var tone = [UInt16](repeating: wall, count: width * height)
        for y in 0..<height {
            for x in 0..<width { luma[y * width + x] = 90 + 25 * sin(Float(x) * 0.5) * cos(Float(y) * 0.4) }
        }
        if let middle {
            let points = hand(at: middle)
            for y in 0..<height {
                for x in 0..<width {
                    let place = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    let gap = HandBones.parents.enumerated().dropFirst().reduce(Float.infinity) { best, bone in
                        let (a, b) = (points[bone.element], points[bone.offset])
                        let line = b - a
                        let along = min(max(simd_dot(place - a, line) / max(simd_length_squared(line), 0.001), 0), 1)
                        return min(best, simd_distance(place, a + line * along))
                    }
                    guard gap < 3 else { continue }
                    let local = place - middle
                    luma[y * width + x] = 165 + 22 * sin(local.x * 0.45) * cos(local.y * 0.38) - gap * 8
                    tone[y * width + x] = skin
                }
            }
        }
        return ImageGrid(width: width, height: height, luma: luma, tone: tone, time: time)
    }

    private func cells(_ motion: ColorMotion?) throws -> SIMD2<Float> {
        try XCTUnwrap(motion).shift * SIMD2(Float(width), Float(height))
    }

    /// A resposta do modelo chega três fotos depois: a cor precisa dizer onde a mão está agora.
    func testColorCoversTheModelDelayAndKeepsFollowing() throws {
        let tracker = ColorTracker()
        let start = SIMD2<Float>(70, 48)
        let step = SIMD2<Float>(3, -1)
        for frame in 0..<4 { tracker.track(grid(start + step * Float(frame), time: 1 + Double(frame) / 60)) }
        let id = try XCTUnwrap(tracker.anchor([unit(hand(at: start))], time: 1).first)
        XCTAssertGreaterThanOrEqual(id, 0)
        var moved = try cells(tracker.motions[id])
        XCTAssertLessThan(simd_distance(moved, step * 3), 0.8)
        for frame in 4..<9 { tracker.track(grid(start + step * Float(frame), time: 1 + Double(frame) / 60)) }
        moved = try cells(tracker.motions[id])
        XCTAssertLessThan(simd_distance(moved, step * 8), 0.9)
        XCTAssertGreaterThan(try XCTUnwrap(tracker.motions[id]).confidence, ColorTracker.minimumConfidence)
    }

    func testSameHandKeepsItsNumberAndTwoHandsDoNotMix() throws {
        let tracker = ColorTracker()
        tracker.track(grid(SIMD2(50, 48), time: 1))
        let (left, right) = (unit(hand(at: SIMD2(50, 48))), unit(hand(at: SIMD2(118, 48))))
        let first = tracker.anchor([left, right], time: 1)
        XCTAssertEqual(Set(first).count, 2)
        tracker.track(grid(SIMD2(52, 48), time: 1.03))
        XCTAssertEqual(tracker.anchor([right, left], time: 1.03), [first[1], first[0]])
    }

    func testHandThatLeftIsNotTrusted() throws {
        let tracker = ColorTracker()
        tracker.track(grid(SIMD2(80, 48), time: 1))
        let id = try XCTUnwrap(tracker.anchor([unit(hand(at: SIMD2(80, 48)))], time: 1).first)
        tracker.track(grid(nil, time: 1.02))
        XCTAssertLessThan(tracker.motions[id]?.confidence ?? 0, ColorTracker.minimumConfidence)
        tracker.track(grid(nil, time: 1.02 + ColorTracker.patience))
        XCTAssertNil(tracker.motions[id], "sem confirmação do modelo a mão é esquecida")
    }

    func testUnknownPhotoIsIgnored() {
        XCTAssertEqual(ColorTracker().anchor([unit(hand(at: SIMD2(80, 48)))], time: 5), [-1])
    }

    /// Ida e volta entre o ponto da foto e o ângulo, em cada posição do aparelho.
    func testImagePointsMatchAngles() {
        let half = SIMD2<Float>(0.9, 0.5)
        for interface in [UIInterfaceOrientation.landscapeRight, .landscapeLeft, .portrait, .portraitUpsideDown] {
            let (a, b) = (SIMD2<Float>(0.1, -0.2), SIMD2<Float>(0.25, 0.05))
            let move = HandLandmarkerService.imagePoint(b, halfTangent: half, interface: interface)
                - HandLandmarkerService.imagePoint(a, halfTangent: half, interface: interface)
            let back = HandLandmarkerService.tangentShift(move, halfTangent: half, interface: interface)
            XCTAssertLessThan(simd_distance(back, b - a), 0.0001, "\(interface.rawValue)")
        }
    }

    // MARK: Mão de malha e cenários

    func testHandSkinFollowsTheJoints() throws {
        for hand in Hand.allCases {
            var skin = try XCTUnwrap(HandSkin(hand))
            for joints in [SampleHand.world(), GripPose.joints(hand)] {
                skin.bend(to: joints)
                XCTAssertEqual(skin.positions.count, skin.normals.count)
                XCTAssertTrue(skin.positions.allSatisfy { point in
                    joints.contains { simd_distance($0, point) < 0.075 }
                }, "nenhum ponto se solta da mão")
                for tip in [4, 8, 12, 16, 20] {
                    let gap = skin.positions.map { simd_distance($0, joints[tip]) }.min() ?? 1
                    XCTAssertLessThan(gap, 0.014, "a pele chega à ponta \(tip)")
                }
            }
        }
    }

    func testSceneryHasPanoramaAndNearMesh() throws {
        for kind in [EnvironmentKind.oasis, .chalet, .station] {
            let node = try XCTUnwrap(ScenicEnvironment.node(kind), kind.rawValue)
            let near = try XCTUnwrap(node.childNode(withName: "Perto", recursively: true)?.geometry, kind.rawValue)
            let box = near.boundingBox
            XCTAssertLessThan(box.min.x, -1)
            XCTAssertGreaterThan(box.max.x, 1)
            XCTAssertLessThan(Float(box.max.x - box.min.x), Float(ScenicEnvironment.radius) * 2)
            XCTAssertNotNil(ScenicEnvironment.small(kind))
        }
        XCTAssertNil(ScenicEnvironment.geometry(Data("CEN1".utf8)))
    }

    func testIntroOpensThePortalAndEnds() {
        var line = IntroTimeline()
        XCTAssertEqual(line.gate, 0)
        line.advance(3)
        XCTAssertEqual(line.gate, 0, "o escuro só abre depois da marca")
        XCTAssertEqual(line.logo, 1, accuracy: 0.01)
        line.advance(1)
        XCTAssertGreaterThan(line.gate, 0)
        line.advance(5)
        XCTAssertTrue(line.isFinished)
        XCTAssertGreaterThan(line.gate, .pi, "o portal passa pelas costas")
        var quick = IntroTimeline()
        quick.skip()
        XCTAssertFalse(quick.isFinished)
        XCTAssertEqual(quick.logo, 0.9, accuracy: 0.15)
    }
}
