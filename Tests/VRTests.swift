import SceneKit
import XCTest
@testable import VRBoxOS

@MainActor
final class VRTests: XCTestCase {
    private func makeContext(_ name: String = #function) -> ExperienceContext {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return ExperienceContext(
            services: AppServices(), store: SettingsStore(defaults: defaults), library: LibraryStore(defaults: defaults)
        )
    }

    func testLensCentersAreMirrored() {
        let settings = LensSettings(separation: 60)
        let left = LensGeometry.uniforms(for: .left, settings: settings, screenWidth: 844, aspect: 1.08)
        let right = LensGeometry.uniforms(for: .right, settings: settings, screenWidth: 844, aspect: 1.08)
        XCTAssertEqual(left.center.x + right.center.x, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(left.center.x, 0.5)
    }

    func testLensUniformsMatchShaderLayout() {
        XCTAssertEqual(MemoryLayout<LensUniforms>.stride, 24)
        XCTAssertEqual(MemoryLayout<LensUniforms>.offset(of: \.aspect), 8)
    }

    func testEyesAreSeparatedByLensDistance() {
        let rig = ViewerRig()
        rig.configure(lens: LensSettings(separation: 64))
        let distance = simd_distance(rig.leftCamera.simdWorldPosition, rig.rightCamera.simdWorldPosition)
        XCTAssertEqual(distance, 0.064, accuracy: 0.0001)
        XCTAssertLessThan(rig.leftCamera.simdWorldPosition.x, rig.rightCamera.simdWorldPosition.x)
    }

    func testGazeActivatesOnceUntilUserLooksAway() {
        var selector = GazeSelector()
        let target = GazeTarget(id: "a", position: SIMD3(0, 0, -2), radius: 0.3)
        func step(_ gaze: SIMD3<Float>, select: Bool = false) -> String? {
            selector.update(targets: [target], eye: .zero, gaze: gaze, isSelecting: select, elapsed: 0.5, dwell: 1)
        }
        // Ao entrar já olhando para o alvo, nada abre sozinho.
        for _ in 0..<5 { XCTAssertNil(step(SIMD3(0, 0, -1))) }
        XCTAssertNil(step(SIMD3(1, 0, 0)))
        XCTAssertNil(step(SIMD3(0, 0, -1)))
        XCTAssertEqual(step(SIMD3(0, 0, -1)), "a")
        XCTAssertNil(step(SIMD3(0, 0, -1)))
        XCTAssertNil(step(SIMD3(1, 0, 0)))
        XCTAssertEqual(step(SIMD3(0, 0, -1), select: true), "a")
    }

    func testBlenderModelsLoadWithMovingParts() {
        for hand in Hand.allCases {
            let model = SceneAssets.model(hand.modelName)
            for part in ControllerPart.allCases {
                XCTAssertNotNil(model.childNode(withName: part.nodeName(hand), recursively: true), "\(hand) \(part)")
            }
            // Dobradiça do gatilho a 34 mm do centro, nos eixos do Blender: confirma escala e eixos.
            let trigger = model.childNode(withName: "Trigger", recursively: true)
            XCTAssertEqual(trigger?.simdPosition.y ?? 0, 0.0225, accuracy: 0.0005)
            XCTAssertEqual(trigger?.simdWorldPosition.z ?? 0, -0.0225, accuracy: 0.0005)
        }
        for name in ["HoloPanel", "SystemBar3D", "Icons", "HomeEnvironment", "GamePlatform", "SpaceEnvironment",
                     "RunnerSegmentA", "RunnerSegmentB", "RunnerProps", "ArenaProps"] {
            XCTAssertFalse(SceneAssets.model(name).childNodes.isEmpty, name)
        }
    }

    func testControllerPartsFollowInput() {
        let models = ControllerModels()
        XCTAssertEqual(models.partCount, 12)
        let right = models.root.childNode(withName: "RightController", recursively: true)
        let trigger = right?.childNode(withName: "Trigger", recursively: true)
        let rest = trigger?.simdOrientation.vector
        var input = ControllerInput()
        input.right.trigger = 1
        models.update(input)
        XCTAssertNotEqual(trigger?.simdOrientation.vector, rest)
        models.update(ControllerInput())
        XCTAssertEqual(trigger?.simdOrientation.vector, rest)
    }

    /// Roda cada experiência por dois segundos, pelos mesmos passos usados na tela.
    func testEveryExperienceRuns() {
        let context = makeContext()
        for kind in ExperienceKind.allCases {
            let session = ExperienceSession(kind: kind, isStereo: true, context: context)
            for frame in 0..<120 {
                // Na central, um toque abre o cartão à frente: é testado à parte.
                if frame % 40 == 20, kind != .home { session.tap() }
                session.step(elapsed: 1 / 60, interface: .landscapeRight)
            }
            XCTAssertEqual(session.kind, kind)
            XCTAssertFalse(session.experience.scene.rootNode.childNodes.isEmpty)
            session.close()
        }
    }

    func testTapInHomeOpensAppsInFront() {
        let session = ExperienceSession(kind: .home, isStereo: true, context: makeContext())
        session.step(elapsed: 1 / 60, interface: .landscapeRight)
        session.tap()
        session.step(elapsed: 1 / 60, interface: .landscapeRight)
        XCTAssertEqual(session.kind, .apps)
        XCTAssertNotNil(session.windows)
        session.close()
    }

    /// Desenha as duas imagens fora da tela e confere que não saem pretas nem iguais.
    func testStereoImagesAreDrawnAndDiffer() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let session = ExperienceSession(kind: .home, isStereo: true, context: makeContext())
        session.step(elapsed: 1 / 60, interface: .landscapeRight)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = session.experience.scene
        let images = [session.experience.rig.leftCamera, session.experience.rig.rightCamera].map { camera in
            renderer.pointOfView = camera
            return renderer.snapshot(atTime: 0, with: CGSize(width: 320, height: 300), antialiasingMode: .none).pngData()
        }
        XCTAssertGreaterThan(images[0]?.count ?? 0, 4000)
        XCTAssertNotEqual(images[0], images[1])
    }
}
