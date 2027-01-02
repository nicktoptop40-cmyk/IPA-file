import CoreVideo
import Foundation
import MediaPipeTasksVision
import os
import UIKit
import VideoToolbox

/// Imagem da câmera com a abertura em tangente do meio ângulo, na orientação do sensor.
struct CameraImage: @unchecked Sendable {
    var buffer: CVPixelBuffer
    var time: TimeInterval
    var halfTangent: SIMD2<Float>
}

struct HandDetection {
    var time: TimeInterval
    var hands: [HandLandmarks]
    /// Tempo entre entregar a imagem e receber os pontos, em segundos.
    var latency: TimeInterval
    /// Abertura e orientação da foto, para voltar dos ângulos aos pontos da imagem.
    var halfTangent = SIMD2<Float>(1, 1)
    var interface = UIInterfaceOrientation.landscapeRight
}

/// MediaPipe Hand Landmarker em modo LIVE_STREAM.
///
/// - Usa a GPU (Metal) e passa para a CPU se ela não estiver disponível.
/// - Nunca acumula quadros: enquanto um é analisado, os outros são descartados.
/// - Reduz e converte a imagem em hardware antes do modelo.
/// - Com a economia ligada e sem mãos à vista, procura mais devagar e em resolução menor.
///
/// `submit` deve ser chamado sempre da mesma fila. Os resultados chegam em uma fila do MediaPipe.
final class HandLandmarkerService: @unchecked Sendable {
    enum Backend: String {
        case gpu = "GPU", cpu = "CPU"
    }

    struct Configuration {
        var maximumHands = 2
        var detectionConfidence: Float = 0.55
        var presenceConfidence: Float = 0.55
        var trackingConfidence: Float = 0.5
        var savesPower = true
    }

    private struct Pending {
        var stamp: Int
        var image: CameraImage
        var interface: UIInterfaceOrientation
        var start: TimeInterval
    }

    /// Lado maior da imagem entregue ao modelo. A rede usa 192 a 224 pontos: mais que isto só gasta bateria.
    static let activeWidth = 640
    static let idleWidth = 384
    private static let idleInterval: TimeInterval = 0.12
    private static let idleDelay: TimeInterval = 2
    private static let log = Logger(subsystem: "com.vrboxos.neonwhite", category: "maos")

    private(set) var backend: Backend?
    private let configuration: Configuration
    private let onDetection: @Sendable (HandDetection) -> Void
    private var landmarker: HandLandmarker?
    private let resizer = FrameResizer()

    // Protegidos por `lock`, porque a resposta chega em outra fila.
    private let lock = NSLock()
    private var pending: Pending?
    private var lastHandTime: TimeInterval = 0
    private var lastSubmit: TimeInterval = 0
    private var lastStamp = 0

    init(configuration: Configuration = Configuration(), onDetection: @escaping @Sendable (HandDetection) -> Void) {
        self.configuration = configuration
        self.onDetection = onDetection
    }

    /// Carrega o modelo. Leva algumas centenas de milissegundos: chame fora da fila principal.
    func start() -> Bool {
        guard landmarker == nil else { return true }
        guard let path = Bundle.main.path(forResource: "hand_landmarker", ofType: "task") else {
            Self.log.error("hand_landmarker.task ausente")
            return false
        }
        #if targetEnvironment(simulator)
        let choices: [Backend] = [.cpu]
        #else
        let choices: [Backend] = [.gpu, .cpu]
        #endif
        for choice in choices {
            do {
                landmarker = try HandLandmarker(options: options(path: path, backend: choice))
                backend = choice
                return true
            } catch {
                Self.log.error("\(choice.rawValue) indisponível: \(error.localizedDescription)")
            }
        }
        return false
    }

    private func options(path: String, backend: Backend) -> HandLandmarkerOptions {
        HandLandmarkerOptions(
            baseOptions: BaseOptions(modelAssetPath: path, delegate: backend == .gpu ? .gpu : .cpu),
            runningMode: .liveStream,
            numHands: configuration.maximumHands,
            minHandDetectionConfidence: configuration.detectionConfidence,
            minHandPresenceConfidence: configuration.presenceConfidence,
            minTrackingConfidence: configuration.trackingConfidence,
            liveStreamResultHandler: { [weak self] result, stamp in self?.receive(result, stamp: stamp) }
        )
    }

    /// Entrega um quadro. Devolve falso quando ele foi descartado.
    @discardableResult
    func submit(_ image: CameraImage, interface: UIInterfaceOrientation) -> Bool {
        guard let landmarker else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let plan: (stamp: Int, width: Int)? = lock.withLock {
            // Se uma resposta nunca chegar, meio segundo depois o serviço volta a aceitar quadros.
            if let pending, now - pending.start < 0.5 { return nil }
            let isIdle = configuration.savesPower && now - lastHandTime > Self.idleDelay
            if isIdle, now - lastSubmit < Self.idleInterval { return nil }
            // O MediaPipe exige tempos sempre crescentes, em milissegundos.
            let stamp = max(Int(image.time * 1000), lastStamp + 1)
            lastStamp = stamp
            lastSubmit = now
            pending = Pending(stamp: stamp, image: image, interface: interface, start: now)
            return (stamp, isIdle ? Self.idleWidth : Self.activeWidth)
        }
        guard let plan else { return false }
        do {
            guard let small = resizer.resize(image.buffer, width: plan.width) else {
                lock.withLock { pending = nil }
                return false
            }
            try landmarker.detectAsync(image: MPImage(pixelBuffer: small), timestampInMilliseconds: plan.stamp)
            return true
        } catch {
            Self.log.error("detectAsync: \(error.localizedDescription)")
            lock.withLock { pending = nil }
            return false
        }
    }

    private func receive(_ result: Result<HandLandmarkerResult, any Error>, stamp: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let request = lock.withLock({ () -> Pending? in
            guard let pending, pending.stamp == stamp else { return nil }
            self.pending = nil
            return pending
        }) else { return }
        switch result {
        case .failure(let error):
            Self.log.error("resultado: \(error.localizedDescription)")
        case .success(let value):
            let hands = Self.landmarks(value, halfTangent: request.image.halfTangent, interface: request.interface)
            if !hands.isEmpty { lock.withLock { lastHandTime = now } }
            onDetection(HandDetection(
                time: request.image.time, hands: hands, latency: now - request.start,
                halfTangent: request.image.halfTangent, interface: request.interface
            ))
        }
    }

    // MARK: Conversão

    /// Leva os pontos da imagem do sensor para o referencial da cabeça.
    static func landmarks(
        _ result: HandLandmarkerResult, halfTangent: SIMD2<Float>, interface: UIInterfaceOrientation
    ) -> [HandLandmarks] {
        result.landmarks.indices.compactMap { index in
            guard index < result.worldLandmarks.count, index < result.handedness.count,
                  let side = result.handedness[index].first,
                  result.landmarks[index].count == HandJoint.allCases.count,
                  result.worldLandmarks[index].count == HandJoint.allCases.count else { return nil }
            let image = result.landmarks[index].map { point in
                turn(SIMD2(point.x * 2 - 1, 1 - point.y * 2) * halfTangent, interface)
            }
            // No MediaPipe, Y cresce para baixo e Z para longe da câmera.
            let world = result.worldLandmarks[index].map { point in
                SIMD3(turn(SIMD2(point.x, -point.y), interface), -point.z)
            }
            // Na versão 1.5 o nome já é o da mão real em imagens não espelhadas.
            return HandLandmarks(
                image: image, world: world, label: side.categoryName == "Left" ? .left : .right, score: side.score
            )
        }
    }

    /// Caminho de volta: do ângulo para o ponto da foto, de 0 a 1 com Y para baixo.
    static func imagePoint(_ tangent: SIMD2<Float>, halfTangent: SIMD2<Float>, interface: UIInterfaceOrientation) -> SIMD2<Float> {
        let sensor: SIMD2<Float> = switch interface {
        case .landscapeLeft: -tangent
        case .portrait: SIMD2(-tangent.y, tangent.x)
        case .portraitUpsideDown: SIMD2(tangent.y, -tangent.x)
        default: tangent
        }
        let point = sensor / halfTangent
        return SIMD2((point.x + 1) / 2, (1 - point.y) / 2)
    }

    /// Deslocamento na foto, como fração dela, em ângulo na orientação da tela.
    static func tangentShift(_ shift: SIMD2<Float>, halfTangent: SIMD2<Float>, interface: UIInterfaceOrientation) -> SIMD2<Float> {
        turn(SIMD2(shift.x * 2, -shift.y * 2) * halfTangent, interface)
    }

    /// O modelo acerta em qualquer rotação. Girar só os pontos sai de graça; girar a imagem custaria GPU.
    static func turn(_ point: SIMD2<Float>, _ interface: UIInterfaceOrientation) -> SIMD2<Float> {
        switch interface {
        case .landscapeLeft: -point
        case .portrait: SIMD2(point.y, -point.x)
        case .portraitUpsideDown: SIMD2(-point.y, point.x)
        default: point
        }
    }
}

/// Reduz e converte para BGRA no hardware de vídeo, reaproveitando os mesmos buffers.
final class FrameResizer {
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var size = (width: 0, height: 0)

    func resize(_ source: CVPixelBuffer, width: Int) -> CVPixelBuffer? {
        let original = (width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        guard original.width > 0, original.height > 0 else { return nil }
        let target = min(width, original.width)
        // Altura par, como o conversor de vídeo pede.
        prepare(width: target, height: max(original.height * target / original.width / 2 * 2, 2))
        guard let session, let pool else { return nil }
        var result: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result)
        guard let result, VTPixelTransferSessionTransferImage(session, from: source, to: result) == noErr else { return nil }
        return result
    }

    private func prepare(width: Int, height: Int) {
        if session == nil {
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
            if let session { VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_RealTime, value: kCFBooleanTrue) }
        }
        guard pool == nil || size != (width, height) else { return }
        size = (width, height)
        pool = nil
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
    }

    deinit {
        if let session { VTPixelTransferSessionInvalidate(session) }
    }
}
