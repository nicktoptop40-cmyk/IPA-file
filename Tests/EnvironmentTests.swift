import MetalKit
import SceneKit
import XCTest
@testable import VRBoxOS

@MainActor
final class EnvironmentTests: XCTestCase {
    func testQuickSwitchVisitsEveryEnvironment() {
        var kind = EnvironmentKind.oasis
        var seen: Set<EnvironmentKind> = []
        for _ in 0..<8 {
            seen.insert(kind)
            kind = EnvironmentStage.next(after: kind, hasPhoto: false)
        }
        XCTAssertEqual(kind, .oasis)
        XCTAssertEqual(seen, [.oasis, .chalet, .station, .neonWhite, .night, .aurora, .sunset, .space])
        XCTAssertEqual(EnvironmentStage.next(after: .passthrough, hasPhoto: true), .oasis)
    }

    func testStageSwapsModelAndBackground() {
        let scene = SkyStyle.white.makeScene()
        let stage = EnvironmentStage(scene: scene)
        for kind in EnvironmentKind.allCases {
            stage.apply(kind)
            XCTAssertEqual(scene.background.contents == nil, kind == .passthrough, kind.rawValue)
            XCTAssertLessThanOrEqual(scene.rootNode.childNodes.filter { $0.name?.hasSuffix("Environment") == true }.count, 1)
        }
        XCTAssertTrue(stage.isPassthrough)
    }

    func testCalibrationMeasuresOpenThenPinch() throws {
        var flow = HandCalibrationFlow()
        func run(_ gap: Float?, open: Bool) { for _ in 0..<70 { flow.update(gap: gap, isOpen: open, elapsed: 0.016) } }
        run(nil, open: false)
        XCTAssertEqual(flow.step, .open)
        run(0.1, open: true)
        XCTAssertEqual(flow.step, .pinch)
        run(0.09, open: false)
        XCTAssertEqual(flow.step, .pinch, "sem pinça não avança")
        run(0.018, open: false)
        XCTAssertEqual(flow.step, .done)
        let result = try XCTUnwrap(flow.result)
        XCTAssertGreaterThan(result.pinchOpen, result.pinchClose)
        XCTAssertGreaterThan(result.pinchClose, 0.018)
    }

    /// Mesma conta do shader: o centro da tela cai no ponto certo da foto.
    func testPassthroughFollowsHeadAndScreenSide() {
        let still = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
        let left = simd_quatf(angle: 0.2, axis: SIMD3(0, 1, 0))
        func slope(_ now: simd_quatf, _ interface: UIInterfaceOrientation) -> SIMD2<Float> {
            let value = StreamUniforms.passthrough(now: now, captured: still, interface: interface, view: .one, frame: .one)
            let ray = value.turn * SIMD3<Float>(0, 0, -1)
            return SIMD2(ray.x, ray.y) / -ray.z
        }
        XCTAssertEqual(simd_length(slope(still, .landscapeRight)), 0, accuracy: 0.0001)
        XCTAssertEqual(slope(left, .landscapeRight).x, -tan(0.2), accuracy: 0.001)
        XCTAssertEqual(slope(left, .landscapeLeft).x, tan(0.2), accuracy: 0.001)
    }

    func testShadersExist() throws {
        let library = try XCTUnwrap(MTLCreateSystemDefaultDevice()?.makeDefaultLibrary())
        for name in ["lens_vertex", "lens_fragment", "stream_fragment", "passthrough_fragment"] {
            XCTAssertNotNil(library.makeFunction(name: name), name)
        }
    }

    /// Os triângulos precisam olhar para fora, ou o contorno some.
    func testHandMeshFacesOutward() {
        var mesh = HandMesh()
        for bones in [HandMesh.flesh, HandMesh.skeleton] {
            mesh.rebuild(joints: SampleHand.world(), bones: bones, jointRadius: nil, scale: 1)
            let indices = HandMesh.indices(boneCount: bones.count).map(Int.init)
            XCTAssertEqual(indices.count % 3, 0)
            XCTAssertLessThan(indices.max() ?? 0, mesh.positions.count)
            XCTAssertEqual(mesh.positions.count, mesh.normals.count)
            XCTAssertTrue(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            var wrong = 0
            for start in stride(from: 0, to: indices.count, by: 3) {
                let (a, b, c) = (indices[start], indices[start + 1], indices[start + 2])
                let face = simd_cross(mesh.positions[b] - mesh.positions[a], mesh.positions[c] - mesh.positions[a])
                if simd_dot(face, mesh.normals[a] + mesh.normals[b] + mesh.normals[c]) < -1e-10 { wrong += 1 }
            }
            XCTAssertEqual(wrong, 0)
        }
    }

    func testHandVisualShowsBothStyles() throws {
        let joints = SampleHand.world()
        let pose = try XCTUnwrap(HandPose(joints: joints))
        let models = ControllerModels()
        for style in HandStyle.allCases {
            let frame = HandFrame(right: TrackedHand(pose: pose, joints: joints))
            models.update(ControllerInput(), hands: frame, showsResting: false, style: style)
            let visual = try XCTUnwrap(models.root.childNode(withName: "RightHand", recursively: false))
            XCTAssertFalse(visual.isHidden, "com controles, a mão aparece segurando")
            let controller = try XCTUnwrap(models.root.childNode(withName: "RightController", recursively: false))
            XCTAssertEqual(controller.isHidden, style != .controllers)
        }
    }
}
