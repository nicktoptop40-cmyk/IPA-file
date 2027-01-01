import simd
import XCTest
@testable import VRBoxOS

/// Mãos sintéticas em metros, com origem no centro, dedos para cima e palma voltada para a câmera.
enum SampleHand {
    /// `curl` de 0 (esticado) a 1 (dobrado), do indicador ao mínimo. `gap` separa polegar e indicador.
    static func world(curl: [Float] = [0, 0, 0, 0], gap: Float? = nil) -> [SIMD3<Float>] {
        var points = [SIMD3<Float>](repeating: .zero, count: 21)
        points[1] = SIMD3(0.026, 0.02, 0)
        points[2] = SIMD3(0.045, 0.045, 0)
        points[3] = SIMD3(0.058, 0.068, 0)
        points[4] = SIMD3(0.07, 0.088, 0)
        for finger in 0..<4 {
            let x = 0.028 - Float(finger) * 0.02
            let base = SIMD3<Float>(x, 0.092 - abs(Float(finger) - 1) * 0.006, 0)
            let start = 5 + finger * 4
            points[start] = base
            let bend = curl[finger]
            points[start + 1] = base + SIMD3(0, 0.042 * (1 - bend * 0.55), 0.03 * bend)
            points[start + 2] = points[start + 1] + SIMD3(0, 0.025 * (1 - 2 * bend), 0.01 * bend)
            points[start + 3] = points[start + 2] + SIMD3(0, 0.022 * (1 - 2.4 * bend), 0)
        }
        if let gap { points[4] = points[8] + SIMD3(gap, 0, 0) }
        let middle = points.reduce(.zero, +) / 21
        return points.map { $0 - middle }
    }

    static func seen(_ world: [SIMD3<Float>], at place: SIMD3<Float>, label: Hand = .right) -> HandLandmarks {
        HandLandmarks(
            image: world.map { SIMD2($0.x + place.x, $0.y + place.y) / -($0.z + place.z) }, world: world, label: label, score: 0.95
        )
    }
}

final class HandTests: XCTestCase {
    func testDepthAndJointsMatchKnownHand() throws {
        for place in [SIMD3<Float>(0.1, -0.12, -0.35), SIMD3(-0.25, 0.1, -0.6), SIMD3(0, 0, -0.2)] {
            let shape = SampleHand.world(curl: [0, 0.3, 0.6, 1])
            let hand = SampleHand.seen(shape, at: place)
            let depth = try XCTUnwrap(HandGeometry.depth(of: hand))
            XCTAssertEqual(depth, -place.z, accuracy: 0.002)
            for (joint, truth) in zip(HandGeometry.joints(hand, depth: depth), shape) {
                XCTAssertLessThan(simd_distance(joint, truth + place), 0.003)
            }
        }
    }

    func testPoseFollowsFingers() throws {
        let turn = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3(0.2, 1, 0.4)))
        let pose = try XCTUnwrap(HandPose(joints: SampleHand.world().map { turn.act($0) }))
        XCTAssertGreaterThan(simd_dot(pose.orientation.act(SIMD3(0, 0, -1)), turn.act(SIMD3(0, 1, 0))), 0.97)
        XCTAssertNil(HandPose(joints: []))
        XCTAssertNil(HandPose(joints: [SIMD3<Float>](repeating: .zero, count: 21)))
    }

    private func gesture(_ world: [SIMD3<Float>], frames: Int = 6) -> HandGestures {
        var gestures = HandGestures()
        for _ in 0..<frames { gestures.update(world) }
        return gestures
    }

    func testEveryGestureIsRecognized() {
        XCTAssertEqual(gesture(SampleHand.world()).gesture, .openPalm)
        XCTAssertEqual(gesture(SampleHand.world(curl: [0, 1, 1, 1])).gesture, .point)
        XCTAssertEqual(gesture(SampleHand.world(curl: [0.2, 0, 0, 0], gap: 0.015)).gesture, .pinch)
        let fist = gesture(SampleHand.world(curl: [1, 1, 1, 1], gap: 0.02))
        XCTAssertEqual(fist.gesture, .fist)
        XCTAssertFalse(fist.isPinching, "punho não pode clicar")
    }

    func testPinchClosesAndOpensWithoutFlicker() {
        var gestures = HandGestures()
        func step(_ gap: Float) { gestures.update(SampleHand.world(curl: [0.2, 0, 0, 0], gap: gap)) }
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

    func testCalibrationAdaptsPinch() throws {
        let wide = try XCTUnwrap(HandCalibration.measured(closed: 0.024, open: 0.1))
        XCTAssertGreaterThan(wide.pinchClose, 0.026)
        XCTAssertGreaterThan(wide.pinchOpen, wide.pinchClose)
        XCTAssertNil(HandCalibration.measured(closed: 0.04, open: 0.05), "dedos quase sem diferença: medida inválida")
    }

    func testFilterRemovesTremorAndFollowsMotion() {
        var filter = OneEuroFilter(.init(minimumCutoff: 1.35, beta: 14))
        var spread: Float = 0
        for index in 0..<90 {
            let value = filter.add(SIMD3(index.isMultiple(of: 2) ? 0.003 : -0.003, 0, -0.4), elapsed: 1 / 30)
            if index > 30 { spread = max(spread, abs(value.x)) }
        }
        XCTAssertLessThan(spread, 0.0012, "o tremor cai para menos da metade")
        for index in 1...15 { _ = filter.add(SIMD3(Float(index) * 0.03, 0, -0.4), elapsed: 1 / 30) }
        XCTAssertEqual(filter.value?.x ?? 0, 0.45, accuracy: 0.03)
    }

    func testBonesStopFingersFromBreathing() {
        let truth = SampleHand.world(curl: [0, 0.2, 0.4, 0.8])
        func length(_ hand: [SIMD3<Float>]) -> Float { hand.distance(.indexMCP, .indexPIP) }
        var bones = HandBones()
        var raw: Float = 0
        var steady: Float = 0
        for index in 0..<120 {
            let noisy = truth.map { $0 * (index.isMultiple(of: 2) ? 1.08 : 0.92) }
            let result = bones.steady(noisy)
            XCTAssertLessThan(simd_length(result.reduce(.zero, +) / 21), 0.0001, "a origem continua no centro")
            guard index > 40 else { continue }
            raw = max(raw, abs(length(noisy) - length(truth)))
            steady = max(steady, abs(length(result) - length(truth)))
        }
        XCTAssertLessThan(steady, raw * 0.6)
        // Dobrar os dedos muda ângulos, não ossos: o gesto passa inteiro.
        let fist = SampleHand.world(curl: [0, 0.2, 0.4, 0.8]).map { simd_quatf(angle: 1, axis: SIMD3(0, 0, 1)).act($0) }
        for (a, b) in zip(bones.steady(fist), fist) { XCTAssertLessThan(simd_distance(a, b), 0.004) }
    }

    func testTeleportsAreRefusedButNotForever() {
        var jumps = JumpGuard()
        XCTAssertTrue(jumps.accepts(miss: 0.13, elapsed: 1 / 30), "braço rápido passa")
        XCTAssertFalse(jumps.accepts(miss: 0.6, elapsed: 1 / 30))
        XCTAssertFalse(jumps.accepts(miss: 0.6, elapsed: 2 / 30))
        XCTAssertTrue(jumps.accepts(miss: 0.6, elapsed: 3 / 30), "a mão está mesmo no lugar novo")
    }

    func testExposureRelaxesInTheDark() {
        var limit = ExposureLimit()
        XCTAssertFalse(limit.update(gain: 0.5))
        XCTAssertTrue(limit.update(gain: 0.95))
        XCTAssertFalse(limit.isShort)
        XCTAssertFalse(limit.update(gain: 0.5), "sem ficar trocando no meio do caminho")
        XCTAssertTrue(limit.update(gain: 0.2))
        XCTAssertTrue(limit.isShort)
    }

    func testSwipeNeedsSpeedAndRestsAfterwards() {
        func run(step: Float, vertical: Float = 0, isAllowed: Bool = true) -> [Int] {
            var detector = SwipeDetector()
            return (0..<20).map { index in
                detector.update(
                    position: SIMD3(Float(index) * step, Float(index) * vertical, -0.4), right: SIMD3(1, 0, 0),
                    time: Double(index) / 30, isAllowed: isAllowed
                )
            }.filter { $0 != 0 }
        }
        XCTAssertEqual(run(step: 0.03), [1], "um movimento, uma página")
        XCTAssertEqual(run(step: -0.03), [-1])
        XCTAssertEqual(run(step: 0.005), [])
        XCTAssertEqual(run(step: 0.03, vertical: 0.03), [])
        XCTAssertEqual(run(step: 0.03, isAllowed: false), [])
    }

    func testOpenPalmOpensMenuOnce() {
        var hold = PalmHold()
        func run(_ frames: Int, isOpen: Bool = true, speed: Float = 0.02) -> Int {
            (0..<frames).filter { _ in hold.update(isOpen: isOpen, isUpright: true, speed: speed, elapsed: 1 / 60) }.count
        }
        XCTAssertEqual(run(30), 0)
        XCTAssertEqual(run(90), 1, "segurar não abre de novo")
        _ = run(1, isOpen: false)
        XCTAssertEqual(run(90, speed: 0.8), 0, "mão em movimento não abre o menu")
    }

    /// O clique não pode mudar de alvo quando o indicador dobra.
    func testRayStaysStillDuringPinch() {
        var aim = RayAim()
        let base = SIMD3<Float>(0, 0, -1)
        let finger = simd_normalize(SIMD3<Float>(0.3, 0.2, -1))
        for _ in 0..<120 { aim.update(base: base, finger: finger, isHeld: false, elapsed: 1 / 60) }
        let pointing = aim.offset.act(base)
        XCTAssertGreaterThan(simd_dot(pointing, finger), 0.999)
        for _ in 0..<60 { aim.update(base: base, finger: nil, isHeld: true, elapsed: 1 / 60) }
        XCTAssertGreaterThan(simd_dot(aim.offset.act(base), pointing), 0.99999)
    }

    func testSidesResistModelHesitation() {
        var sides = HandSides()
        func hand(_ x: Float, _ label: Hand) -> HandLandmarks {
            SampleHand.seen(SampleHand.world(), at: SIMD3(x, 0, -0.4), label: label)
        }
        for _ in 0..<5 { XCTAssertNotNil(sides.assign([hand(0.1, .right)])[.right]) }
        XCTAssertNotNil(sides.assign([hand(0.1, .left)])[.right], "um quadro errado não troca a mão")
        var last: [Hand: HandLandmarks] = [:]
        for _ in 0..<15 { last = sides.assign([hand(0.1, .left)]) }
        XCTAssertNotNil(last[.left], "se o modelo insiste, a troca vale")

        var both = HandSides()
        let pair = both.assign([hand(0.2, .right), hand(-0.2, .right)])
        XCTAssertEqual(pair.count, 2, "duas mãos nunca ocupam o mesmo lado")
    }

    func testPointsFollowScreenRotation() {
        let point = SIMD2<Float>(0.3, 0.1)
        XCTAssertEqual(HandLandmarkerService.turn(point, .landscapeRight), point)
        XCTAssertEqual(HandLandmarkerService.turn(point, .landscapeLeft), -point)
        let portrait = HandLandmarkerService.turn(point, .portrait)
        XCTAssertEqual(HandLandmarkerService.turn(portrait, .portraitUpsideDown), point)
    }

    // MARK: Modelo real

    /// Passa uma foto pelo mesmo caminho da câmera, em LIVE_STREAM.
    private func detect(_ name: String, frames: Int) throws -> [HandDetection] {
        let url = try XCTUnwrap(Bundle(for: HandTests.self).url(forResource: name, withExtension: "jpg"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ] as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        let canvas = try XCTUnwrap(CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let box = DetectionBox()
        let service = HandLandmarkerService(configuration: .init(savesPower: false)) { box.add($0) }
        XCTAssertTrue(service.start(), "o modelo precisa estar no app")
        let half = SIMD2<Float>(0.7, 0.7 * Float(image.height) / Float(image.width))
        for index in 0..<frames {
            let sent = service.submit(CameraImage(buffer: buffer, time: 1 + Double(index) / 30, halfTangent: half), interface: .landscapeRight)
            XCTAssertTrue(sent)
            let limit = Date().addingTimeInterval(20)
            while box.all.count <= index, Date() < limit { Thread.sleep(forTimeInterval: 0.005) }
        }
        return box.all
    }

    func testModelFindsTwoRightHandsInPhoto() throws {
        let detection = try XCTUnwrap(detect("right_hands", frames: 3).last)
        XCTAssertEqual(detection.hands.count, 2)
        for hand in detection.hands {
            XCTAssertEqual(hand.label, .right, "imagem não espelhada: o nome é o da mão real")
            XCTAssertGreaterThan(hand.score, 0.8)
            XCTAssertEqual(gesture(hand.world).gesture, .openPalm)
            let depth = try XCTUnwrap(HandGeometry.depth(of: hand))
            XCTAssertNotNil(HandPose(joints: HandGeometry.joints(hand, depth: depth)))
        }
    }

    func testModelGesturesInPhotos() throws {
        for (name, goal) in [("pointing_up", HandGesture.point), ("fist", .fist)] {
            let found = try detect(name, frames: 8)
            XCTAssertEqual(found.count, 8, "nenhum quadro pode se perder")
            var gestures = HandGestures()
            for hand in found.compactMap(\.hands.first) { gestures.update(hand.world) }
            XCTAssertEqual(gestures.gesture, goal, name)
        }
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

private final class DetectionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [HandDetection] = []
    var all: [HandDetection] { lock.withLock { items } }
    func add(_ item: HandDetection) { lock.withLock { items.append(item) } }
}
