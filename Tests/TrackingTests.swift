import simd
import XCTest
@testable import VRBoxOS

final class TrackingTests: XCTestCase {
    private func assertEqual(_ a: SIMD3<Float>, _ b: SIMD3<Float>, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), 0.001, "\(a) difere de \(b)", line: line)
    }

    private func assertLooksForward(_ orientation: simd_quatf, line: UInt = #line) {
        assertEqual(orientation.act(SIMD3(0, 0, -1)), SIMD3(0, 0, -1), line: line)
        assertEqual(orientation.act(SIMD3(0, 1, 0)), SIMD3(0, 1, 0), line: line)
    }

    /// iPhone em pé, de frente para o usuário: inclinação de 90 graus em torno de X.
    func testPortraitPhoneLooksForward() {
        let attitude = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
        assertLooksForward(HeadMath.cameraOrientation(attitude: attitude, interface: .portrait))
    }

    /// Deitado como no headset: o lado direito do aparelho (X) aponta para cima ou para baixo.
    func testLandscapePhoneLooksForward() {
        // Colunas: onde X, Y e Z do aparelho apontam na referência com Z para cima.
        let right = simd_quatf(simd_float3x3(SIMD3(0, 0, 1), SIMD3(-1, 0, 0), SIMD3(0, -1, 0)))
        assertLooksForward(HeadMath.cameraOrientation(attitude: right, interface: .landscapeRight))
        let left = simd_quatf(simd_float3x3(SIMD3(0, 0, -1), SIMD3(1, 0, 0), SIMD3(0, -1, 0)))
        assertLooksForward(HeadMath.cameraOrientation(attitude: left, interface: .landscapeLeft))
    }

    func testARCameraMatchesInterface() {
        let identity = HeadMath.identity
        assertLooksForward(HeadMath.cameraOrientation(arCamera: identity, interface: .landscapeRight))
        let portrait = HeadMath.cameraOrientation(arCamera: identity, interface: .portrait)
        // Em retrato, o topo do aparelho é o -X da câmera do ARKit.
        assertEqual(portrait.act(SIMD3(0, 1, 0)), SIMD3(-1, 0, 0))
    }

    func testAnglesRoundTrip() {
        let angles = HeadAngles(yaw: 0.7, pitch: -0.4, roll: 0.2)
        let result = HeadMath.angles(of: HeadMath.orientation(angles))
        XCTAssertEqual(result.yaw, 0.7, accuracy: 0.001)
        XCTAssertEqual(result.pitch, -0.4, accuracy: 0.001)
        XCTAssertEqual(result.roll, 0.2, accuracy: 0.001)
    }

    func testSensitivityScalesYaw() {
        let pose = HeadMath.orientation(HeadAngles(yaw: 0.3))
        let result = HeadMath.angles(of: HeadMath.scaled(pose, sensitivity: 2))
        XCTAssertEqual(result.yaw, 0.6, accuracy: 0.001)
    }

    func testSmoothingDoesNotDependOnFrameRate() {
        XCTAssertEqual(HeadMath.blend(smoothing: 0, elapsed: 0.016), 1)
        let one = HeadMath.blend(smoothing: 0.5, elapsed: 0.032)
        let half = HeadMath.blend(smoothing: 0.5, elapsed: 0.016)
        XCTAssertEqual(1 - (1 - half) * (1 - half), one, accuracy: 0.0001)
    }

    @MainActor
    func testTouchLookMovesPoseWithoutSensors() {
        let tracker = HeadTracker()
        tracker.look(deltaYaw: 0.5, deltaPitch: 0)
        let pose = tracker.update(elapsed: 0.016, interface: .landscapeRight, settings: AppSettings())
        XCTAssertEqual(HeadMath.angles(of: pose.orientation).yaw, 0.5, accuracy: 0.001)
        XCTAssertEqual(tracker.status, .unavailable)
    }
}
