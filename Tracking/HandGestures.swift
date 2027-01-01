import Foundation
import simd

enum HandGesture: String, CaseIterable {
    case none, pinch, point, openPalm, fist

    var label: String {
        switch self {
        case .none: "Mão livre"
        case .pinch: "Pinça"
        case .point: "Apontar"
        case .openPalm: "Mão aberta"
        case .fist: "Punho"
        }
    }
}

/// Medidas da mão de quem usa o app, gravadas na calibração.
struct HandCalibration: Codable, Equatable {
    /// Distância entre polegar e indicador que fecha e que abre a pinça, em metros.
    var pinchClose: Float
    var pinchOpen: Float

    static let standard = HandCalibration()

    /// `closed` e `open` são as medianas medidas com os dedos juntos e separados.
    static func measured(closed: Float, open: Float) -> HandCalibration? {
        guard closed > 0, open - closed > 0.02 else { return nil }
        let close = min(max(closed + (open - closed) * 0.22, 0.016), 0.038)
        return HandCalibration(pinchClose: close, pinchOpen: min(close + 0.017, open * 0.85))
    }

    init(pinchClose: Float = 0.026, pinchOpen: Float = 0.043) {
        self.pinchClose = pinchClose
        self.pinchOpen = pinchOpen
    }
}

/// Reconhece os gestos pela forma da mão em metros, então a distância até a câmera não importa.
/// Todos os limites têm histerese, para o gesto não piscar na fronteira.
struct HandGestures: Equatable {
    var calibration: HandCalibration
    private(set) var gesture = HandGesture.none
    private(set) var isPinching = false
    private(set) var isFist = false
    /// 0 com os dedos afastados, 1 com eles encostados.
    private(set) var pinchStrength: Float = 0
    private var closedFrames = 0
    private var fistFrames = 0
    private var candidate = HandGesture.none
    private var candidateFrames = 0

    init(calibration: HandCalibration = .standard) {
        self.calibration = calibration
    }

    /// Quanto um dedo está esticado: ponta ÷ articulação do meio, medidas a partir do punho.
    /// No modelo real, dedos esticados passam de 1,3 e dobrados ficam abaixo de 0,85.
    static func reach(_ joints: [SIMD3<Float>], tip: HandJoint, middle: HandJoint) -> Float {
        joints.distance(.wrist, tip) / max(joints.distance(.wrist, middle), 0.01)
    }

    mutating func update(_ joints: [SIMD3<Float>]) {
        guard joints.count == HandJoint.allCases.count else { return }
        let index = Self.reach(joints, tip: .indexTip, middle: .indexPIP)
        let others = [
            Self.reach(joints, tip: .middleTip, middle: .middlePIP), Self.reach(joints, tip: .ringTip, middle: .ringPIP),
            Self.reach(joints, tip: .littleTip, middle: .littlePIP)
        ]
        updateFist(longest: max(index, others.max() ?? 0))
        updatePinch(gap: joints.distance(.thumbTip, .indexTip), index: index)

        let seen: HandGesture
        if isFist {
            seen = .fist
        } else if isPinching {
            seen = .pinch
        } else if index > 1.18, others.allSatisfy({ $0 < 1.05 }) {
            seen = .point
        } else if index > 1.18, others.allSatisfy({ $0 > 1.18 }) {
            seen = .openPalm
        } else {
            seen = .none
        }
        settle(seen)
    }

    private mutating func updateFist(longest: Float) {
        if isFist {
            if longest > 1.1 { isFist = false }
            return
        }
        // A pinça também dobra os dedos: durante ela, só um punho bem fechado conta.
        fistFrames = longest < (isPinching ? 0.82 : 0.95) ? fistFrames + 1 : 0
        if fistFrames >= 3 { isFist = true }
    }

    private mutating func updatePinch(gap: Float, index: Float) {
        let span = max(calibration.pinchOpen + 0.03 - calibration.pinchClose, 0.01)
        pinchStrength = isFist ? 0 : min(max((calibration.pinchOpen + 0.03 - gap) / span, 0), 1)
        if isPinching {
            if gap > calibration.pinchOpen || isFist { isPinching = false }
            closedFrames = 0
        } else if gap < calibration.pinchClose, !isFist, index > 0.85 {
            // Dois quadros seguidos evitam o clique por um ponto mal detectado.
            closedFrames += 1
            if closedFrames >= 2 { isPinching = true }
        } else {
            closedFrames = 0
        }
    }

    /// Pinça e punho já foram confirmados. Os outros gestos esperam três quadros iguais.
    private mutating func settle(_ seen: HandGesture) {
        candidateFrames = seen == candidate ? candidateFrames + 1 : 1
        candidate = seen
        if seen == .pinch || seen == .fist || candidateFrames >= 3 { gesture = seen }
    }
}

/// Movimento lateral rápido da mão aberta.
struct SwipeDetector {
    static let distance: Float = 0.13
    private static let window: TimeInterval = 0.35
    private static let rest: TimeInterval = 0.7

    private var trail: [(time: TimeInterval, position: SIMD3<Float>)] = []
    private var readyAt: TimeInterval = 0

    /// Devolve o sentido do movimento: -1 para a esquerda, 1 para a direita, 0 sem gesto.
    /// `right` é o lado direito de quem olha, no espaço do corpo.
    mutating func update(position: SIMD3<Float>, right: SIMD3<Float>, time: TimeInterval, isAllowed: Bool) -> Int {
        guard isAllowed, time >= readyAt else {
            trail = []
            return 0
        }
        trail.append((time, position))
        trail.removeAll { time - $0.time > Self.window }
        guard trail.count >= 3, let first = trail.first else { return 0 }
        let move = position - first.position
        let side = simd_dot(move, right)
        guard abs(side) > Self.distance, abs(side) > 1.8 * abs(move.y) else { return 0 }
        trail = []
        // O descanso ignora a volta da mão.
        readyAt = time + Self.rest
        return side > 0 ? 1 : -1
    }
}

/// Mão aberta, em pé e parada por um instante: abre o menu principal.
struct PalmHold {
    static let duration: Float = 0.7
    private(set) var progress: Float = 0
    private var isSpent = false

    /// Verdadeiro só no quadro em que o gesto se completa.
    mutating func update(isOpen: Bool, isUpright: Bool, speed: Float, elapsed: Float) -> Bool {
        guard isOpen, isUpright else {
            progress = 0
            isSpent = false
            return false
        }
        guard !isSpent else { return false }
        // Um tremor faz o anel recuar, sem recomeçar do zero.
        progress = speed < 0.22 ? progress + elapsed / Self.duration : max(progress - elapsed * 3, 0)
        guard progress >= 1 else { return false }
        progress = 0
        isSpent = true
        return true
    }
}

/// Mantém o raio estável: ele segue o dedo que aponta e não pula quando a pinça dobra o indicador.
struct RayAim {
    /// Desvio entre o raio do ombro, muito estável, e a direção do dedo.
    private(set) var offset = HeadMath.identity

    /// `finger` é a direção do indicador, só quando a mão aponta. Na pinça o desvio fica congelado.
    mutating func update(base: SIMD3<Float>, finger: SIMD3<Float>?, isHeld: Bool, elapsed: Float) {
        guard !isHeld else { return }
        var goal = HeadMath.identity
        var speed: Float = 2.5
        if let finger, simd_dot(finger, base) > 0.2 {
            goal = simd_quatf(from: base, to: finger)
            speed = 9
        }
        offset = simd_slerp(offset, goal, 1 - exp(-speed * elapsed))
    }
}
