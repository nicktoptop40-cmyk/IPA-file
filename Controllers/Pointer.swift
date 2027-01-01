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
    /// Punho fechado: pega a janela por qualquer ponto.
    var isGrabbing = false

    static func hand(_ hand: Hand, _ tracked: TrackedHand, head: HeadPose) -> Pointer {
        // O nó do indicador quase não se mexe durante a pinça, então o cursor fica parado no clique.
        let origin = tracked.joints.isEmpty ? tracked.pose.position : tracked.joints[.indexMCP]
        return Pointer(
            source: .hand(hand), origin: origin,
            direction: simd_normalize(tracked.aim.act(shoulderRay(hand, pose: tracked.pose, head: head))),
            isDown: tracked.isPinching, isGrabbing: tracked.isFist
        )
    }

    /// Controle Bluetooth e mão juntos: a mão mira, e os botões do controle clicam ou seguram.
    /// Com uma só mão à vista, valem os botões dos dois lados.
    func pressed(by pad: ControllerInput, isOnlyHand: Bool) -> Pointer {
        guard case .hand(let hand) = source else { return self }
        let sides = isOnlyHand ? [pad.left, pad.right] : [hand == .left ? pad.left : pad.right]
        var result = self
        result.isDown = isDown || sides.contains { $0.trigger > 0.5 || $0.primary }
        result.isGrabbing = isGrabbing || sides.contains { $0.grip > 0.5 }
        return result
    }

    /// Do ombro através da palma: treme muito menos do que o giro do pulso.
    static func shoulderRay(_ hand: Hand, pose: HandPose, head: HeadPose) -> SIMD3<Float> {
        let yaw = HeadMath.angles(of: head.orientation).yaw
        let turn = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        let shoulder = head.position + turn.act(SIMD3(hand.side * 0.15, -0.17, 0.04))
        return simd_normalize(pose.position - shoulder)
    }
}
