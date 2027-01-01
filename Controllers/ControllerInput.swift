import simd

struct HandInput: Equatable {
    /// X para a direita, Y para a frente: -1...1.
    var stick = SIMD2<Float>.zero
    var trigger: Float = 0
    var grip: Float = 0
    /// A na mão direita, X na esquerda.
    var primary = false
    /// B na mão direita, Y na esquerda.
    var secondary = false
    var menu = false

    func merged(with other: HandInput) -> HandInput {
        HandInput(
            stick: simd_length(stick) >= simd_length(other.stick) ? stick : other.stick,
            trigger: max(trigger, other.trigger),
            grip: max(grip, other.grip),
            primary: primary || other.primary,
            secondary: secondary || other.secondary,
            menu: menu || other.menu
        )
    }
}

struct ControllerInput: Equatable {
    var left = HandInput()
    var right = HandInput()

    func merged(with other: ControllerInput) -> ControllerInput {
        ControllerInput(left: left.merged(with: other.left), right: right.merged(with: other.right))
    }

    var isSelecting: Bool {
        right.primary || left.primary || right.trigger > 0.5 || left.trigger > 0.5
    }

    /// Analógico mais inclinado entre as duas mãos.
    var strongestStick: SIMD2<Float> {
        simd_length(left.stick) >= simd_length(right.stick) ? left.stick : right.stick
    }

    /// Nomes dos comandos ativos, para a demonstração de botões.
    var activeNames: [String] {
        var names: [String] = []
        if left.primary { names.append("X") }
        if left.secondary { names.append("Y") }
        if right.primary { names.append("A") }
        if right.secondary { names.append("B") }
        if left.menu || right.menu { names.append("Menu") }
        if left.trigger > 0.1 { names.append("Gatilho E") }
        if right.trigger > 0.1 { names.append("Gatilho D") }
        if left.grip > 0.1 { names.append("Grip E") }
        if right.grip > 0.1 { names.append("Grip D") }
        if simd_length(left.stick) > 0.15 { names.append("Analógico E") }
        if simd_length(right.stick) > 0.15 { names.append("Analógico D") }
        return names
    }
}

enum Hand: CaseIterable {
    case left, right

    var modelName: String { self == .left ? "LeftController" : "RightController" }
    var side: Float { self == .left ? -1 : 1 }
    var other: Hand { self == .left ? .right : .left }
}

/// Peças móveis dos modelos. Os nomes são os objetos criados no Blender.
enum ControllerPart: CaseIterable {
    case thumbstick, trigger, grip, primary, secondary, menu

    func nodeName(_ hand: Hand) -> String {
        switch self {
        case .thumbstick: "Thumbstick"
        case .trigger: "Trigger"
        case .grip: "Grip"
        case .primary: hand == .left ? "ButtonX" : "ButtonA"
        case .secondary: hand == .left ? "ButtonY" : "ButtonB"
        case .menu: hand == .left ? "ButtonMenu" : "ButtonSystem"
        }
    }

    /// Deslocamento e giro em relação ao repouso, nos eixos do modelo (Y à frente, Z para o polegar).
    func offset(_ input: HandInput, hand: Hand) -> (translation: SIMD3<Float>, rotation: simd_quatf) {
        let still = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        func press(_ isDown: Bool) -> (SIMD3<Float>, simd_quatf) {
            (SIMD3(0, 0, isDown ? -0.0014 : 0), still)
        }
        switch self {
        case .thumbstick:
            let forward = simd_quatf(angle: -input.stick.y * 0.38, axis: SIMD3(1, 0, 0))
            let sideways = simd_quatf(angle: input.stick.x * 0.38, axis: SIMD3(0, 1, 0))
            return (.zero, sideways * forward)
        case .trigger:
            return (.zero, simd_quatf(angle: -input.trigger * 0.34, axis: SIMD3(1, 0, 0)))
        case .grip:
            // O grip fica no lado interno e afunda em direção ao cabo.
            return (SIMD3(hand.side * input.grip * 0.0026, 0, 0), still)
        case .primary: return press(input.primary)
        case .secondary: return press(input.secondary)
        case .menu: return press(input.menu)
        }
    }
}
