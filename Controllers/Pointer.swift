import simd

/// Raio que aponta para a cena, vindo de uma mão, do olhar ou de um dedo na tela.
struct Pointer: Equatable {
    enum Source: Hashable {
        case hand(Hand), gaze, touch
    }

    var source: Source
    /// No espaço do corpo do usuário.
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>
    /// Pinça, gatilho ou toque mantido.
    var isDown: Bool

    /// Aponta do ombro através da mão: treme muito menos do que usar o giro do pulso.
    static func hand(_ hand: Hand, _ tracked: TrackedHand, head: HeadPose) -> Pointer {
        let yaw = HeadMath.angles(of: head.orientation).yaw
        let turn = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        let shoulder = head.position + turn.act(SIMD3(hand.side * 0.15, -0.17, 0.04))
        return Pointer(
            source: .hand(hand), origin: tracked.pose.position,
            direction: simd_normalize(tracked.pose.position - shoulder), isDown: tracked.isPinching
        )
    }
}
