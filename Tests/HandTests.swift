import simd
import Vision
import XCTest
@testable import VRBoxOS

final class HandTests: XCTestCase {
    /// Projeta uma mão conhecida, como a câmera faria.
    private func landmarks(_ pose: HandPose, pinchGap: Float = 0.08, fingerReach: Float = 0.17) -> HandLandmarks {
        var points: [HandJoint: SIMD2<Float>] = [:]
        func add(_ joint: HandJoint, _ local: SIMD3<Float>) {
            points[joint] = HandPoseSolver.project(pose.orientation.act(local) + pose.position)
        }
        for item in HandPoseSolver.palm { add(item.joint, item.point) }
        let tip = 0.055 - fingerReach
        add(.indexTip, SIMD3(0, 0.03, tip))
        add(.middleTip, SIMD3(0, 0.006, tip))
        add(.ringTip, SIMD3(0, -0.014, tip))
        add(.littleTip, SIMD3(0, -0.032, tip))
        add(.thumbTip, SIMD3(0, 0.03 + pinchGap, tip))
        return HandLandmarks(points: points)
    }

    private func turnError(_ a: simd_quatf, _ b: simd_quatf) -> Float {
        2 * acos(min(abs(simd_dot(a.vector, b.vector)), 1)) * 180 / .pi
    }

    func testSolverRecoversKnownPoses() throws {
        // Dorso e palma, com inclinações usuais à frente do corpo.
        for yaw in [-0.5, 0, 0.5, 1.4, -1.4] as [Float] {
            for pitch in [0.3, 0.9] as [Float] {
                let turn = simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                    * simd_quatf(angle: 1.2, axis: SIMD3(0, 0, 1))
                let truth = HandPose(position: SIMD3(0.08, -0.1, -0.42), orientation: turn)
                // O ponto de partida é uma leitura anterior próxima, como no uso real.
                let near = HandPose(
                    position: truth.position + SIMD3(0.01, 0.01, 0.02),
                    orientation: turn * simd_quatf(angle: 0.15, axis: SIMD3(0, 1, 0))
                )
                let result = try XCTUnwrap(HandPoseSolver.solve(landmarks(truth), previous: near))
                XCTAssertLessThan(simd_distance(result.position, truth.position), 0.015, "\(yaw) \(pitch)")
                XCTAssertLessThan(turnError(result.orientation, turn), 8, "\(yaw) \(pitch)")
            }
        }
    }

    func testSolverFindsPositionWithoutHistory() throws {
        let turn = simd_quatf(angle: 1.1, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: 1.5, axis: SIMD3(0, 0, 1))
        let truth = HandPose(position: SIMD3(-0.1, -0.05, -0.4), orientation: turn)
        let result = try XCTUnwrap(HandPoseSolver.solve(landmarks(truth), previous: nil))
        XCTAssertLessThan(simd_distance(result.position, truth.position), 0.05)
    }

    func testSolverRejectsTooFewPoints() {
        XCTAssertNil(HandPoseSolver.solve(HandLandmarks(points: [.wrist: .zero, .indexBase: SIMD2(0.1, 0.1)]), previous: nil))
    }

    func testPinchClosesAndOpensWithoutFlicker() {
        var gestures = HandGestures()
        func step(_ gap: Float) {
            var points: [HandJoint: SIMD2<Float>] = [
                .wrist: SIMD2(0, -0.25), .middleBase: SIMD2(0, 0),
                .middleTip: SIMD2(0, 0.2), .ringTip: SIMD2(0.05, 0.2), .littleTip: SIMD2(0.1, 0.18)
            ]
            points[.indexTip] = SIMD2(-0.05, 0.15)
            points[.thumbTip] = SIMD2(-0.05 - gap / 0.4, 0.15)
            gestures.update(HandLandmarks(points: points), depth: 0.4)
        }
        step(0.09)
        XCTAssertFalse(gestures.isPinching)
        step(0.02)
        XCTAssertFalse(gestures.isPinching, "um quadro só não basta")
        step(0.02)
        XCTAssertTrue(gestures.isPinching)
        step(0.035)
        XCTAssertTrue(gestures.isPinching, "entre os limites a pinça se mantém")
        step(0.06)
        XCTAssertFalse(gestures.isPinching)
    }

    func testFistIsNotAPinch() {
        var gestures = HandGestures()
        let fist = HandLandmarks(points: [
            .wrist: SIMD2(0, -0.2), .middleBase: SIMD2(0, 0), .indexTip: SIMD2(-0.04, -0.05), .middleTip: SIMD2(0, -0.05),
            .ringTip: SIMD2(0.03, -0.05), .littleTip: SIMD2(0.06, -0.06), .thumbTip: SIMD2(-0.03, -0.05)
        ])
        for _ in 0..<5 { gestures.update(fist, depth: 0.4) }
        XCTAssertTrue(gestures.isFist)
        XCTAssertFalse(gestures.isPinching)
    }

    func testFilterRemovesTremorAndFollowsMotion() {
        var filter = HandFilter()
        var spread: Float = 0
        for index in 0..<90 {
            let noise: Float = index.isMultiple(of: 2) ? 0.003 : -0.003
            let value = filter.add(HandPose(position: SIMD3(noise, 0, -0.4)), elapsed: 1 / 30)
            if index > 30 { spread = max(spread, abs(value.position.x)) }
        }
        XCTAssertLessThan(spread, 0.0022)
        for index in 1...15 { _ = filter.add(HandPose(position: SIMD3(Float(index) * 0.03, 0, -0.4)), elapsed: 1 / 30) }
        XCTAssertEqual(filter.pose?.position.x ?? 0, 0.45, accuracy: 0.05)
    }

    func testRepeatedChiralityIsSplitByPosition() {
        let near = HandLandmarks(points: [.wrist: SIMD2(-0.3, 0)])
        let far = HandLandmarks(points: [.wrist: SIMD2(0.4, 0)])
        let hands = HandCamera.assign([(.right, far), (.right, near)])
        XCTAssertEqual(hands[.left]?[.wrist]?.x, -0.3)
        XCTAssertEqual(hands[.right]?[.wrist]?.x, 0.4)
    }

    /// O controle ocupa o lugar da mão: a empunhadura fica dentro da palma.
    @MainActor
    func testControllerReplacesHand() throws {
        let models = ControllerModels()
        var frame = HandFrame()
        let pose = HandPose(position: SIMD3(0.2, -0.1, -0.4), orientation: simd_quatf(angle: 0.4, axis: SIMD3(0, 1, 0)))
        frame.right = TrackedHand(pose: pose, isPinching: true, pinchStrength: 1)
        models.update(frame.input, hands: frame, showsResting: false)
        let right = try XCTUnwrap(models.root.childNode(withName: "RightController", recursively: true))
        let left = try XCTUnwrap(models.root.childNode(withName: "LeftController", recursively: true))
        XCTAssertFalse(right.isHidden)
        XCTAssertTrue(left.isHidden)
        let grip = right.simdConvertPosition(SIMD3(0, -0.032, 0.026), to: models.root)
        XCTAssertLessThan(simd_distance(grip, pose.position), 0.03)
        XCTAssertTrue(frame.input.isSelecting)
    }
}
