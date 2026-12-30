import AVFoundation
import Observation
import QuartzCore
import UIKit
import Vision

/// Uma mão pronta para a cena, no espaço do corpo do usuário.
struct TrackedHand: Equatable {
    var pose: HandPose
    var isPinching = false
    var isFist = false
    var pinchStrength: Float = 0
}

struct HandFrame: Equatable {
    var left: TrackedHand?
    var right: TrackedHand?

    subscript(_ hand: Hand) -> TrackedHand? {
        get { hand == .left ? left : right }
        set { if hand == .left { left = newValue } else { right = newValue } }
    }

    var isEmpty: Bool { left == nil && right == nil }

    /// Pinça vira gatilho e punho fechado vira Grip.
    var input: ControllerInput {
        func read(_ hand: TrackedHand?) -> HandInput {
            guard let hand else { return HandInput() }
            return HandInput(trigger: hand.isPinching ? 1 : 0, grip: hand.isFist ? 1 : 0)
        }
        return ControllerInput(left: read(left), right: read(right))
    }
}

/// Rastreia as duas mãos pela câmera traseira, com o Vision no próprio aparelho.
/// As imagens não são gravadas nem enviadas. A câmera do headset precisa estar descoberta.
@MainActor
@Observable
final class HandTracker {
    enum Status: Equatable {
        case off, searching, tracking(Int), cameraDenied, unavailable

        var label: String {
            switch self {
            case .off: "Mãos desligadas"
            case .searching: "Mostre as mãos para a câmera"
            case .tracking(let count): count == 1 ? "1 mão rastreada" : "\(count) mãos rastreadas"
            case .cameraDenied: "Câmera sem permissão"
            case .unavailable: "Câmera indisponível"
            }
        }
    }

    private struct HandState {
        var filter = HandFilter()
        var gestures = HandGestures()
        var raw: HandPose?
        var lastSeen: TimeInterval = -10
    }

    private(set) var status = Status.off

    /// A câmera fica à frente dos olhos quando o iPhone está no headset.
    private static let cameraOffset = SIMD3<Float>(0, 0, -0.07)
    private static let memory: TimeInterval = 0.35

    @ObservationIgnored private var camera: HandCamera?
    @ObservationIgnored private var states: [Hand: HandState] = [:]
    @ObservationIgnored private var headHistory: [(time: TimeInterval, pose: HeadPose)] = []
    @ObservationIgnored private var lastDetection: TimeInterval = 0
    @ObservationIgnored private var request = 0

    func start(settings: AppSettings) {
        stop()
        guard settings.handTracking else { return }
        request += 1
        let current = request
        status = .searching
        Task {
            let isGranted = await AVCaptureDevice.requestAccess(for: .video)
            guard current == request else { return }
            guard isGranted else {
                status = .cameraDenied
                return
            }
            let camera = HandCamera()
            // Em 6DOF o ARKit já é dono da câmera e entrega as imagens.
            if settings.trackingMode == .threeDOF {
                let isRunning = await camera.start(framesPerSecond: settings.quality == .ultra ? 60 : 30)
                guard current == request else {
                    camera.stop()
                    return
                }
                guard isRunning else {
                    status = .unavailable
                    return
                }
            }
            self.camera = camera
        }
    }

    func stop() {
        request += 1
        camera?.stop()
        camera = nil
        states = [:]
        headHistory = []
        status = .off
    }

    func update(head: HeadPose, arImage: CameraImage?, interface: UIInterfaceOrientation) -> HandFrame {
        guard let camera else { return HandFrame() }
        let now = CACurrentMediaTime()
        headHistory.append((now, head))
        if headHistory.count > 40 { headHistory.removeFirst() }
        camera.setInterface(interface)
        if let arImage { camera.submit(arImage) }

        if let detection = camera.latest, detection.time > lastDetection {
            lastDetection = detection.time
            absorb(detection)
        }

        var frame = HandFrame()
        for (hand, state) in states where now - state.lastSeen < Self.memory {
            guard let pose = state.filter.predicted(after: Float(now - state.lastSeen)) else { continue }
            frame[hand] = TrackedHand(
                pose: pose, isPinching: state.gestures.isPinching,
                isFist: state.gestures.isFist, pinchStrength: state.gestures.pinchStrength
            )
        }
        let count = (frame.left == nil ? 0 : 1) + (frame.right == nil ? 0 : 1)
        let value: Status = count == 0 ? .searching : .tracking(count)
        if status != value { status = value }
        return frame
    }

    private func absorb(_ detection: HandDetection) {
        // Usa a pose da cabeça no instante da foto, para a mão não escorregar quando a cabeça gira.
        let head = headHistory.min { abs($0.time - detection.time) < abs($1.time - detection.time) }?.pose ?? HeadPose()
        for (hand, landmarks) in detection.hands {
            var state = states[hand] ?? HandState()
            let isRecent = detection.time - state.lastSeen < Self.memory
            if !isRecent { state = HandState() }
            guard let pose = HandPoseSolver.solve(landmarks, previous: isRecent ? state.raw : nil) else { continue }
            state.raw = pose
            state.gestures.update(landmarks, depth: -pose.position.z)
            let inBody = HandPose(
                position: head.position + head.orientation.act(pose.position + Self.cameraOffset),
                orientation: head.orientation * pose.orientation
            )
            _ = state.filter.add(inBody, elapsed: Float(detection.time - state.lastSeen))
            state.lastSeen = detection.time
            states[hand] = state
        }
    }
}

/// Imagem da câmera com a abertura em tangente do meio ângulo, na orientação do sensor.
struct CameraImage {
    var buffer: CVPixelBuffer
    var time: TimeInterval
    var halfTangent: SIMD2<Float>
}

struct HandDetection {
    var time: TimeInterval
    var hands: [Hand: HandLandmarks]
}

/// Captura e detecção em uma fila própria. Só a detecção mais nova é guardada.
final class HandCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "vrboxos.hands", qos: .userInteractive)
    private let lock = NSLock()
    private var stored: HandDetection?
    private var isBusy = false
    private var interface = UIInterfaceOrientation.landscapeRight
    private var session: AVCaptureSession?
    private var halfTangent = SIMD2<Float>(0.7, 0.4)

    var latest: HandDetection? {
        lock.withLock { stored }
    }

    func setInterface(_ value: UIInterfaceOrientation) {
        lock.withLock { interface = value }
    }

    func start(framesPerSecond: Double) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.configure(framesPerSecond: framesPerSecond)) }
        }
    }

    func stop() {
        queue.async {
            self.session?.stopRunning()
            self.session = nil
        }
    }

    private func configure(framesPerSecond: Double) -> Bool {
        // A ultra-angular enxerga as mãos em uma área muito maior.
        guard let device = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .inputPriority
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)

        let usable = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width >= 1024 && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= framesPerSecond }
        }
        let smallest = usable.min {
            let first = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let second = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            if first.width != second.width { return first.width < second.width }
            return $0.videoFieldOfView > $1.videoFieldOfView
        }
        if let smallest, (try? device.lockForConfiguration()) != nil {
            device.activeFormat = smallest
            let duration = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        }
        session.commitConfiguration()

        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let horizontal = tan(device.activeFormat.videoFieldOfView * .pi / 360)
        halfTangent = SIMD2(horizontal, horizontal * Float(size.height) / Float(max(size.width, 1)))
        session.startRunning()
        self.session = session
        return session.isRunning
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        detect(CameraImage(buffer: buffer, time: time, halfTangent: halfTangent))
    }

    /// Recebe a imagem do ARKit e descarta se a anterior ainda está em análise.
    func submit(_ image: CameraImage) {
        let canRun = lock.withLock {
            guard !isBusy, image.time > stored?.time ?? 0 else { return false }
            isBusy = true
            return true
        }
        guard canRun else { return }
        queue.async {
            self.detect(image)
            self.lock.withLock { self.isBusy = false }
        }
    }

    private func detect(_ image: CameraImage) {
        let interface = lock.withLock { self.interface }
        // O Vision acerta mais com a imagem em pé, e os pontos já saem no referencial da cabeça.
        let orientation: CGImagePropertyOrientation = switch interface {
        case .landscapeLeft: .down
        case .portrait: .right
        case .portraitUpsideDown: .left
        default: .up
        }
        let isRotated = orientation == .right || orientation == .left
        let half = isRotated ? SIMD2(image.halfTangent.y, image.halfTangent.x) : image.halfTangent
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        try? VNImageRequestHandler(cvPixelBuffer: image.buffer, orientation: orientation).perform([request])

        let found = (request.results ?? []).compactMap { observation -> (VNChirality, HandLandmarks)? in
            guard let points = try? observation.recognizedPoints(.all) else { return nil }
            var result: [HandJoint: SIMD2<Float>] = [:]
            for joint in HandJoint.allCases {
                guard let point = points[joint.visionName], point.confidence > 0.35 else { continue }
                result[joint] = (SIMD2(Float(point.location.x), Float(point.location.y)) * 2 - 1) * half
            }
            return (observation.chirality, HandLandmarks(points: result))
        }
        let detection = HandDetection(time: image.time, hands: Self.assign(found))
        lock.withLock { stored = detection }
    }

    /// Separa as mãos. Se o Vision repetir o lado, vale a posição na imagem.
    static func assign(_ found: [(VNChirality, HandLandmarks)]) -> [Hand: HandLandmarks] {
        func x(_ hand: HandLandmarks) -> Float { hand[.wrist]?.x ?? hand[.middleBase]?.x ?? 0 }
        if found.count == 2, found[0].0 == found[1].0 || found.contains(where: { $0.0 == .unknown }) {
            let sorted = found.map(\.1).sorted { x($0) < x($1) }
            return [.left: sorted[0], .right: sorted[1]]
        }
        var result: [Hand: HandLandmarks] = [:]
        for (chirality, hand) in found {
            let side: Hand = chirality == .unknown ? (x(hand) < 0 ? .left : .right) : (chirality == .left ? .left : .right)
            result[side] = hand
        }
        return result
    }
}

private extension HandJoint {
    var visionName: VNHumanHandPoseObservation.JointName {
        switch self {
        case .wrist: .wrist
        case .thumbBase: .thumbCMC
        case .thumbTip: .thumbTip
        case .indexBase: .indexMCP
        case .indexTip: .indexTip
        case .middleBase: .middleMCP
        case .middleTip: .middleTip
        case .ringBase: .ringMCP
        case .ringTip: .ringTip
        case .littleBase: .littleMCP
        case .littleTip: .littleTip
        }
    }
}
