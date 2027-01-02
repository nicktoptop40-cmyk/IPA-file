import AVFoundation
import Observation
import QuartzCore
import UIKit

/// Uma mão pronta para a cena, no espaço do corpo do usuário.
struct TrackedHand: Equatable {
    var pose: HandPose
    var isPinching = false
    var isFist = false
    var pinchStrength: Float = 0
    var gesture = HandGesture.none
    /// As 21 articulações. Vazio quando só a pose é conhecida.
    var joints: [SIMD3<Float>] = []
    /// Desvio do raio do ombro para a direção do indicador.
    var aim = HeadMath.identity
    /// 0...1 enquanto a mão aberta espera para abrir o menu.
    var menuProgress: Float = 0
}

struct HandFrame: Equatable {
    var left: TrackedHand?
    var right: TrackedHand?
    /// Passada lateral da mão neste quadro: -1 para a esquerda, 1 para a direita.
    var swipe = 0
    /// A mão aberta completou o gesto de menu neste quadro.
    var opensMenu = false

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

/// Nota do rastreamento, para a barra e a cor do indicador.
enum TrackingQuality: Int, Comparable {
    case none, poor, fair, good

    static func < (a: TrackingQuality, b: TrackingQuality) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .none: "Sem mãos"
        case .poor: "Sinal fraco"
        case .fair: "Sinal médio"
        case .good: "Sinal ótimo"
        }
    }

    var color: UIColor {
        switch self {
        case .none: UIColor(white: 0.6, alpha: 1)
        case .poor: UIColor(red: 1, green: 0.25, blue: 0.35, alpha: 1)
        case .fair: UIColor(red: 1, green: 0.75, blue: 0.1, alpha: 1)
        case .good: UIColor(red: 0.1, green: 0.95, blue: 0.55, alpha: 1)
        }
    }

    /// `score` é a certeza do modelo, `rate` os quadros por segundo e `jitter` o salto médio entre fotos, em metros.
    static func grade(score: Float, rate: Float, jitter: Float) -> TrackingQuality {
        if score > 0.85, rate > 20, jitter < 0.012 { return .good }
        if score > 0.65, rate > 11, jitter < 0.03 { return .fair }
        return .poor
    }
}

/// Transforma as detecções do MediaPipe em mãos estáveis na cena.
/// As imagens não são gravadas nem enviadas. A câmera do headset precisa estar descoberta.
@MainActor
@Observable
final class HandTracker {
    enum Status: Equatable {
        case off, searching, tracking(Int), cameraDenied, unavailable, modelFailed

        var label: String {
            switch self {
            case .off: "Mãos desligadas"
            case .searching: "Mostre as mãos para a câmera"
            case .tracking(let count): count == 1 ? "1 mão rastreada" : "\(count) mãos rastreadas"
            case .cameraDenied: "Câmera sem permissão"
            case .unavailable: "Câmera indisponível"
            case .modelFailed: "Modelo das mãos não abriu"
            }
        }
    }

    private struct HandState {
        var filter: HandFilter
        var gestures: HandGestures
        var swipe = SwipeDetector()
        var hold = PalmHold()
        var aim = RayAim()
        var bones = HandBones()
        var jumps = JumpGuard()
        var score: Float = 0
        var jitter: Float = 0
        var lastSeen: TimeInterval = -10
        /// Articulações da última resposta do modelo, no referencial da câmera, e o instante da foto dela.
        var anchor: [SIMD3<Float>] = []
        var anchorTime: TimeInterval = -10
        var blob = -1
    }

    private(set) var status = Status.off
    private(set) var quality = TrackingQuality.none
    /// GPU ou CPU, e o atraso médio do modelo em milissegundos.
    private(set) var backend: HandLandmarkerService.Backend?
    private(set) var latency = 0

    /// A câmera fica à frente dos olhos quando o iPhone está no headset.
    private static let cameraOffset = SIMD3<Float>(0, 0, -0.07)
    /// Tempo que a mão continua na cena depois de sumir da imagem.
    private static let memory: TimeInterval = 0.35

    @ObservationIgnored private var camera: HandCamera?
    @ObservationIgnored private var states: [Hand: HandState] = [:]
    @ObservationIgnored private var sides = HandSides()
    @ObservationIgnored private var headHistory: [(time: TimeInterval, pose: HeadPose)] = []
    @ObservationIgnored private var lastDetection: TimeInterval = 0
    @ObservationIgnored private var lastUpdate: TimeInterval = 0
    @ObservationIgnored private var lastPublish: TimeInterval = 0
    @ObservationIgnored private var rate: Float = 0
    @ObservationIgnored private var delay: Double = 0
    @ObservationIgnored private var pendingSwipe = 0
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var settings = AppSettings()

    /// A câmera serve às mãos e ao passthrough, juntos ou separados.
    static func needsCamera(_ settings: AppSettings) -> Bool {
        settings.handTracking || settings.environment == .passthrough
    }

    func start(settings: AppSettings) {
        stop()
        self.settings = settings
        guard Self.needsCamera(settings) else { return }
        request += 1
        let current = request
        status = settings.handTracking ? .searching : .off
        Task {
            let isGranted = await AVCaptureDevice.requestAccess(for: .video)
            guard current == request else { return }
            guard isGranted else {
                status = .cameraDenied
                return
            }
            let camera = HandCamera(usesColor: settings.colorTracking)
            // Em 6DOF o ARKit já é dono da câmera e entrega as imagens.
            if settings.trackingMode == .threeDOF {
                let isRunning = await camera.startCapture(
                    framesPerSecond: settings.quality == .economy || settings.powerSaving ? 30 : 60,
                    minimumWidth: settings.environment == .passthrough ? 1920 : 1280
                )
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
            guard settings.handTracking else { return }
            let backend = await camera.startDetection(savesPower: settings.handPowerSaving)
            guard current == request else { return }
            self.backend = backend
            if backend == nil { status = .modelFailed }
        }
    }

    func stop() {
        request += 1
        camera?.stop()
        camera = nil
        states = [:]
        sides = HandSides()
        headHistory = []
        lastDetection = 0
        rate = 0
        pendingSwipe = 0
        status = .off
        quality = .none
        backend = nil
    }

    /// Imagem da câmera e a pose da cabeça no instante da foto, para o passthrough.
    var passthrough: (image: CameraImage, head: HeadPose)? {
        guard let image = camera?.latestImage else { return nil }
        return (image, head(at: image.time))
    }

    /// Aplica ajustes que não exigem reabrir a câmera.
    func apply(_ settings: AppSettings) {
        self.settings = settings
    }

    func update(head: HeadPose, arImage: CameraImage?, interface: UIInterfaceOrientation) -> HandFrame {
        guard let camera else { return HandFrame() }
        let now = CACurrentMediaTime()
        let elapsed = Float(min(max(now - lastUpdate, 0), 0.1))
        lastUpdate = now
        headHistory.append((now, head))
        if headHistory.count > 40 { headHistory.removeFirst() }
        camera.setInterface(interface)
        if let arImage { camera.submit(arImage) }

        if let (detection, motions) = camera.latest {
            if detection.time > lastDetection {
                let gap = Float(detection.time - lastDetection)
                if gap < 1 { rate += (1 / max(gap, 0.005) - rate) * 0.1 }
                lastDetection = detection.time
                delay += (detection.latency - delay) * 0.1
                absorb(detection, motions: motions)
            } else {
                advance(motions, detection: detection)
            }
        }
        let frame = makeFrame(now: now, head: head, elapsed: elapsed)
        publish(frame, now: now)
        return frame
    }

    private func makeFrame(now: TimeInterval, head: HeadPose, elapsed: Float) -> HandFrame {
        var frame = HandFrame()
        frame.swipe = pendingSwipe
        pendingSwipe = 0
        for hand in Hand.allCases {
            guard var state = states[hand], now - state.lastSeen < Self.memory,
                  let joints = state.filter.predicted(after: Float(now - state.lastSeen)),
                  let pose = HandPose(joints: joints) else { continue }
            let gesture = state.gestures.gesture
            // Dedos para cima, na altura do olhar: uma mão em repouso no colo não abre o menu.
            let isUpright = pose.orientation.act(SIMD3(0, 0, -1)).y > 0.6
            let isComplete = state.hold.update(
                isOpen: gesture == .openPalm, isUpright: isUpright, speed: simd_length(state.filter.speed), elapsed: elapsed
            )
            if isComplete { frame.opensMenu = true }
            let finger = joints[.indexTip] - joints[.indexMCP]
            state.aim.update(
                base: Pointer.shoulderRay(hand, pose: pose, head: head),
                finger: gesture == .point && simd_length(finger) > 0.02 ? simd_normalize(finger) : nil,
                isHeld: state.gestures.pinchStrength > 0.45 || state.gestures.isFist, elapsed: elapsed
            )
            states[hand] = state
            frame[hand] = TrackedHand(
                pose: pose, isPinching: state.gestures.isPinching, isFist: state.gestures.isFist,
                pinchStrength: state.gestures.pinchStrength, gesture: gesture, joints: joints,
                aim: state.aim.offset, menuProgress: state.hold.progress
            )
        }
        return frame
    }

    private func head(at time: TimeInterval) -> HeadPose {
        headHistory.min { abs($0.time - time) < abs($1.time - time) }?.pose ?? HeadPose()
    }

    /// Leva as articulações da foto do modelo até a foto mais nova, pelo que a cor mediu.
    static func shifted(_ joints: [SIMD3<Float>], by motion: ColorMotion, detection: HandDetection) -> [SIMD3<Float>] {
        let move = HandLandmarkerService.tangentShift(motion.shift, halfTangent: detection.halfTangent, interface: detection.interface)
        return joints.map { SIMD3($0.x - move.x * $0.z, $0.y - move.y * $0.z, $0.z) }
    }

    /// Entre duas respostas do modelo, cada foto nova da câmera move a mão pela cor.
    private func advance(_ motions: [Int: ColorMotion], detection: HandDetection) {
        for (hand, var state) in states {
            guard let motion = motions[state.blob], motion.anchorTime == state.anchorTime, motion.time > state.lastSeen,
                  motion.confidence > ColorTracker.minimumConfidence else { continue }
            let head = head(at: motion.time)
            let joints = Self.shifted(state.anchor, by: motion, detection: detection).map {
                head.position + head.orientation.act($0 + Self.cameraOffset)
            }
            state.filter.add(joints, elapsed: Float(motion.time - state.lastSeen))
            state.lastSeen = motion.time
            states[hand] = state
        }
    }

    private func absorb(_ detection: HandDetection, motions: [Int: ColorMotion]) {
        for (hand, seen) in sides.assign(detection.hands) {
            var landmarks = seen
            var state = states[hand] ?? makeState()
            landmarks.world = state.bones.steady(landmarks.world)
            guard let raw = HandGeometry.depth(of: landmarks) else { continue }
            // A cor já sabe onde a mão está na foto mais nova: o atraso do modelo não aparece.
            let motion = motions[landmarks.blob].flatMap {
                $0.anchorTime == detection.time && $0.confidence > ColorTracker.minimumConfidence ? $0 : nil
            }
            let time = max(motion?.time ?? detection.time, state.lastSeen + 0.004)
            // Usa a pose da cabeça no instante da foto, para a mão não escorregar quando a cabeça gira.
            let head = head(at: motion?.time ?? detection.time)
            let right = HeadMath.rotation(HeadMath.angles(of: head.orientation).yaw, 0, 1, 0).act(SIMD3(1, 0, 0))
            func place(_ joints: [SIMD3<Float>]) -> [SIMD3<Float>] {
                (motion.map { Self.shifted(joints, by: $0, detection: detection) } ?? joints).map {
                    head.position + head.orientation.act($0 + Self.cameraOffset)
                }
            }
            let elapsed = Float(time - state.lastSeen)
            if elapsed > Float(Self.memory) {
                // A mão é da mesma pessoa: os ossos aprendidos continuam valendo.
                let bones = state.bones
                state = makeState()
                state.bones = bones
            } else if let expected = state.filter.predicted(after: elapsed) {
                let found = place(HandGeometry.joints(landmarks, depth: raw, scale: Float(settings.handScale)))
                if !state.jumps.accepts(miss: simd_distance(found[.middleMCP], expected[.middleMCP]), elapsed: elapsed) {
                    states[hand] = state
                    continue
                }
            }
            state.gestures.calibration = settings.handCalibration
            state.gestures.update(landmarks.world)

            let depth = state.filter.add(depth: raw, elapsed: elapsed)
            state.anchor = HandGeometry.joints(landmarks, depth: depth, scale: Float(settings.handScale))
            state.anchorTime = detection.time
            state.blob = landmarks.blob
            let joints = place(state.anchor)
            let before = state.filter.predicted(after: elapsed)
            state.filter.add(joints, elapsed: elapsed)
            if let before {
                let miss = zip(before, joints).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) } / Float(joints.count)
                state.jitter += (miss - state.jitter) * 0.15
            }
            state.score += (landmarks.score - state.score) * (state.score == 0 ? 1 : 0.2)
            state.lastSeen = time
            let gesture = state.gestures.gesture
            let swipe = state.swipe.update(
                position: joints[.middleMCP], right: right, time: time,
                isAllowed: gesture == .openPalm || gesture == .none
            )
            if swipe != 0 { pendingSwipe = swipe }
            states[hand] = state
        }
    }

    private func makeState() -> HandState {
        HandState(
            filter: HandFilter(smoothing: Float(settings.handSmoothing)),
            gestures: HandGestures(calibration: settings.handCalibration)
        )
    }

    /// Estado para a interface, cinco vezes por segundo: o SwiftUI não precisa de mais.
    private func publish(_ frame: HandFrame, now: TimeInterval) {
        guard settings.handTracking, status != .modelFailed else { return }
        let count = (frame.left == nil ? 0 : 1) + (frame.right == nil ? 0 : 1)
        let value: Status = count == 0 ? .searching : .tracking(count)
        if status != value { status = value }
        guard now - lastPublish > 0.2 else { return }
        lastPublish = now
        let visible = Hand.allCases.filter { frame[$0] != nil }.compactMap { states[$0] }
        let grade = visible.map { TrackingQuality.grade(score: $0.score, rate: rate, jitter: $0.jitter) }.min() ?? .none
        if quality != grade { quality = grade }
        let milliseconds = Int((delay * 1000).rounded())
        if latency != milliseconds { latency = milliseconds }
    }
}
