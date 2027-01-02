import AVFoundation
import UIKit

/// Câmera traseira numa fila própria. Entrega quadros ao MediaPipe e guarda o mais novo para o passthrough.
/// Em 6DOF o ARKit é o dono da câmera, e as imagens dele entram por `submit`.
final class HandCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "vrboxos.hands", qos: .userInteractive)
    private let lock = NSLock()
    private var service: HandLandmarkerService?
    private var session: AVCaptureSession?
    private var device: AVCaptureDevice?
    private var exposure = ExposureLimit()
    private var lastExposureCheck: TimeInterval = 0
    private var halfTangent = SIMD2<Float>(0.7, 0.4)

    /// Só na fila da câmera.
    private let color: ColorTracker?

    // Protegidos por `lock`.
    private var detection: HandDetection?
    private var motions: [Int: ColorMotion] = [:]
    private var image: CameraImage?
    private var isBusy = false
    private var interface = UIInterfaceOrientation.landscapeRight

    /// Última resposta do modelo e o quanto cada mão andou desde a foto dela, sempre do mesmo instante.
    var latest: (detection: HandDetection, motions: [Int: ColorMotion])? { lock.withLock { detection.map { ($0, motions) } } }
    var latestImage: CameraImage? { lock.withLock { image } }

    init(usesColor: Bool) {
        color = usesColor ? ColorTracker() : nil
    }

    func setInterface(_ value: UIInterfaceOrientation) {
        lock.withLock { interface = value }
    }

    /// Carrega o modelo. Devolve o processador em uso, ou nil se ele não abriu.
    func startDetection(savesPower: Bool) async -> HandLandmarkerService.Backend? {
        await withCheckedContinuation { continuation in
            queue.async {
                let service = HandLandmarkerService(configuration: .init(savesPower: savesPower)) { [weak self] value in
                    self?.receive(value)
                }
                if service.start() { self.service = service }
                continuation.resume(returning: self.service?.backend)
            }
        }
    }

    func startCapture(framesPerSecond: Double, minimumWidth: Int32) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.configure(framesPerSecond: framesPerSecond, minimumWidth: minimumWidth))
            }
        }
    }

    func stop() {
        queue.async {
            self.session?.stopRunning()
            self.session = nil
            self.device = nil
            self.service = nil
            self.lock.withLock { self.image = nil }
        }
    }

    private func configure(framesPerSecond: Double, minimumWidth: Int32) -> Bool {
        // A ultra-angular enxerga as mãos em uma área muito maior.
        guard let device = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .inputPriority
        let output = AVCaptureVideoDataOutput()
        // Um quadro velho só aumentaria o atraso da mão.
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)

        // O menor formato que serve: o modelo reduz a imagem de qualquer jeito.
        func formats(at rate: Double) -> [AVCaptureDevice.Format] {
            device.formats.filter { format in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return size.width >= minimumWidth && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= rate }
            }
        }
        // Nem toda ultra-angular chega a 60 fotos por segundo.
        let framesPerSecond = formats(at: framesPerSecond).isEmpty ? min(framesPerSecond, 30) : framesPerSecond
        let usable = formats(at: framesPerSecond)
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
            applyExposure(to: device)
            device.unlockForConfiguration()
        }
        session.commitConfiguration()

        let format = device.activeFormat
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        // A correção de distorção da ultra-angular também corta um pouco o campo de visão.
        let corrected = format.geometricDistortionCorrectedVideoFieldOfView
        let view = device.isGeometricDistortionCorrectionEnabled && corrected > 0 ? corrected : format.videoFieldOfView
        let horizontal = tan(view * .pi / 360)
        halfTangent = SIMD2(horizontal, horizontal * Float(size.height) / Float(max(size.width, 1)))
        session.startRunning()
        self.session = session
        self.device = device
        return session.isRunning
    }

    /// Precisa do `lockForConfiguration`. A exposição continua automática, só com um teto.
    private func applyExposure(to device: AVCaptureDevice) {
        let limit = CMTime(seconds: ExposureLimit.short, preferredTimescale: 100_000)
        let format = device.activeFormat
        let isPossible = limit >= format.minExposureDuration && limit <= format.maxExposureDuration
        device.activeMaxExposureDuration = exposure.isShort && isPossible ? limit : .invalid
    }

    /// Uma vez por segundo, vê se a sala escureceu ou clareou.
    private func checkExposure(at time: TimeInterval) {
        guard let device, time - lastExposureCheck > 1 else { return }
        lastExposureCheck = time
        guard exposure.update(gain: device.iso / max(device.activeFormat.maxISO, 1)),
              (try? device.lockForConfiguration()) != nil else { return }
        applyExposure(to: device)
        device.unlockForConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        process(CameraImage(buffer: buffer, time: time, halfTangent: halfTangent))
        checkExposure(at: time)
    }

    /// Recebe a imagem do ARKit e descarta se a anterior ainda está na fila.
    func submit(_ value: CameraImage) {
        let canRun = lock.withLock {
            guard !isBusy, value.time > image?.time ?? 0 else { return false }
            isBusy = true
            return true
        }
        guard canRun else { return }
        queue.async {
            self.process(value)
            self.lock.withLock { self.isBusy = false }
        }
    }

    private func process(_ value: CameraImage) {
        let interface = lock.withLock {
            image = value
            return self.interface
        }
        service?.submit(value, interface: interface)
        guard let color, service != nil, let grid = ImageGrid(value.buffer, time: value.time) else { return }
        color.track(grid)
        let found = color.motions
        lock.withLock { motions = found }
    }

    /// A resposta do modelo vira o novo ponto de partida do rastreamento por cor.
    private func receive(_ value: HandDetection) {
        guard let color else {
            lock.withLock { detection = value }
            return
        }
        queue.async {
            var value = value
            let points = value.hands.map { hand in
                hand.image.map { HandLandmarkerService.imagePoint($0, halfTangent: value.halfTangent, interface: value.interface) }
            }
            for (index, blob) in color.anchor(points, time: value.time).enumerated() { value.hands[index].blob = blob }
            let found = color.motions
            self.lock.withLock {
                self.detection = value
                self.motions = found
            }
        }
    }
}
