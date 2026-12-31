import ARKit
import AVFoundation
import CoreMotion
import Observation

/// Pose da cabeça a partir dos sensores do iPhone.
/// 3DOF usa CoreMotion (só orientação). 6DOF usa ARKit e precisa da câmera traseira livre.
@MainActor
@Observable
final class HeadTracker {
    private(set) var status: TrackingStatus = .unavailable
    /// Ângulos para exibição, atualizados dez vezes por segundo.
    private(set) var angles = HeadAngles()
    private(set) var isCameraDenied = false

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var arSession: ARSession?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var raw = HeadPose()
    @ObservationIgnored private var filtered = HeadMath.identity
    @ObservationIgnored private var hasReading = false
    @ObservationIgnored private var yawOrigin: Float = 0
    @ObservationIgnored private var positionOrigin = SIMD3<Float>.zero
    @ObservationIgnored private var needsRecenter = true
    @ObservationIgnored private var touchLook = HeadAngles()
    @ObservationIgnored private var publishTimer: Float = 0

    func start(settings: AppSettings) {
        stop()
        isRunning = true
        needsRecenter = true
        if settings.trackingMode == .sixDOF, ARWorldTrackingConfiguration.isSupported {
            startCameraTracking(settings: settings)
        } else {
            startMotion(driftCorrection: settings.driftCorrection)
        }
    }

    func stop() {
        isRunning = false
        motion.stopDeviceMotionUpdates()
        arSession?.pause()
        arSession = nil
        hasReading = false
        touchLook = HeadAngles()
        setStatus(.unavailable)
    }

    /// Define a direção e a posição atuais como centro.
    func recenter() {
        needsRecenter = true
        touchLook = HeadAngles()
    }

    /// Olhar com o dedo: usado quando não há sensores, como no simulador.
    func look(deltaYaw: Float, deltaPitch: Float) {
        guard status == .unavailable else { return }
        touchLook.yaw += deltaYaw
        touchLook.pitch = min(max(touchLook.pitch + deltaPitch, -1.4), 1.4)
    }

    func update(elapsed: Float, interface: UIInterfaceOrientation, settings: AppSettings) -> HeadPose {
        readSensors(interface: interface)
        guard hasReading else {
            publish(touchLook, elapsed: elapsed)
            return HeadPose(orientation: HeadMath.orientation(touchLook))
        }
        if needsRecenter {
            needsRecenter = false
            yawOrigin = HeadMath.angles(of: raw.orientation).yaw
            positionOrigin = raw.position
            filtered = raw.orientation
        }
        let step = HeadMath.blend(smoothing: Float(settings.smoothing), elapsed: elapsed)
        filtered = simd_slerp(filtered, raw.orientation, step)

        let undoYaw = HeadMath.rotation(-yawOrigin, 0, 1, 0)
        let pose = HeadPose(
            orientation: HeadMath.scaled(undoYaw * filtered, sensitivity: Float(settings.sensitivity)),
            position: undoYaw.act(raw.position - positionOrigin)
        )
        publish(HeadMath.angles(of: pose.orientation), elapsed: elapsed)
        return pose
    }

    /// Imagem atual do ARKit, para rastrear as mãos sem abrir a câmera duas vezes.
    var cameraImage: CameraImage? {
        guard let frame = arSession?.currentFrame else { return nil }
        let size = frame.camera.imageResolution
        let focal = frame.camera.intrinsics.columns.0.x
        return CameraImage(
            buffer: frame.capturedImage, time: frame.timestamp,
            halfTangent: SIMD2(Float(size.width), Float(size.height)) / (2 * focal)
        )
    }

    private func startMotion(driftCorrection: Bool) {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1 / 100
        // A referência corrigida usa o magnetômetro para segurar a deriva horizontal.
        let corrected = CMAttitudeReferenceFrame.xArbitraryCorrectedZVertical
        let canCorrect = driftCorrection && CMMotionManager.availableAttitudeReferenceFrames().contains(corrected)
        motion.startDeviceMotionUpdates(using: canCorrect ? corrected : .xArbitraryZVertical)
    }

    private func startCameraTracking(settings: AppSettings) {
        Task {
            let isGranted = await AVCaptureDevice.requestAccess(for: .video)
            guard isRunning else { return }
            isCameraDenied = !isGranted
            guard isGranted else {
                startMotion(driftCorrection: settings.driftCorrection)
                return
            }
            let session = ARSession()
            let configuration = ARWorldTrackingConfiguration()
            configuration.worldAlignment = .gravity
            // A ultra-angular, quando o ARKit a oferece, mantém as mãos visíveis perto do corpo.
            if settings.handTracking, let wide = ARWorldTrackingConfiguration.supportedVideoFormats.first(
                where: { $0.captureDeviceType == .builtInUltraWideCamera }
            ) {
                configuration.videoFormat = wide
            }
            session.run(configuration)
            arSession = session
        }
    }

    private func readSensors(interface: UIInterfaceOrientation) {
        if let camera = arSession?.currentFrame?.camera {
            let transform = camera.transform
            raw.orientation = HeadMath.cameraOrientation(arCamera: simd_quatf(transform), interface: interface)
            raw.position = SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
            hasReading = true
            // Com rastreamento limitado, só a orientação continua confiável.
            if case .normal = camera.trackingState {
                setStatus(.active6DOF)
            } else {
                setStatus(.active3DOF)
            }
        } else if let attitude = motion.deviceMotion?.attitude.quaternion {
            let device = simd_quatf(
                ix: Float(attitude.x), iy: Float(attitude.y), iz: Float(attitude.z), r: Float(attitude.w)
            )
            raw = HeadPose(orientation: HeadMath.cameraOrientation(attitude: device, interface: interface))
            hasReading = true
            setStatus(.active3DOF)
        }
    }

    private func setStatus(_ value: TrackingStatus) {
        if status != value { status = value }
    }

    private func publish(_ value: HeadAngles, elapsed: Float) {
        publishTimer += elapsed
        guard publishTimer >= 0.1 else { return }
        publishTimer = 0
        if angles != value { angles = value }
    }
}
