import Foundation
import simd

/// Locomoção pelos braços: a mão que encosta em algo gruda, e o corpo anda no sentido contrário do puxão.
/// Ao soltar, a velocidade do empurrão vira salto. Vale para chão, parede e teto.
struct GorillaLocomotion {
    static let headRadius: Float = 0.2
    static let bodyRadius: Float = 0.24
    /// Do olho ao centro da esfera do corpo. O olho fica a 0,74 m do chão.
    static let bodyDrop: Float = 0.5
    static let handRadius: Float = 0.07
    static let armLength: Float = 1.3
    static let gravity: Float = 9.8
    static let maximumSpeed: Float = 7.5
    static let jumpMultiplier: Float = 1.15
    /// Folga para a mão continuar presa depois de encostar.
    static let grip: Float = 0.06
    /// Distância em que a mão presa se solta sozinha.
    static let unstickDistance: Float = 1
    static let walkSpeed: Float = 4.8
    private static let historyLength = 7

    enum Event: Equatable {
        case handTouched(Int, speed: Float), launched, jumped
    }

    struct HandState {
        var position = SIMD3<Float>.zero
        var isTracked = false
        var isTouching = false
    }

    /// Posições relativas a `position`, já giradas para o mundo.
    struct Input {
        var head = SIMD3<Float>.zero
        /// Esquerda e direita. Nil quando a mão não está visível.
        var hands: [SIMD3<Float>?] = [nil, nil]
        /// Velocidade pedida pelo analógico ou pelo toque.
        var drive = SIMD3<Float>.zero
        var isJumping = false
    }

    var position: SIMD3<Float>
    var velocity = SIMD3<Float>.zero
    private(set) var hands = [HandState(), HandState()]
    private(set) var isGrounded = false
    private var history: [SIMD3<Float>] = []

    init(position: SIMD3<Float>) {
        self.position = position
    }

    var isHolding: Bool { hands.contains(where: \.isTouching) }

    mutating func update(elapsed: Float, input: Input, world: CollisionWorld) -> [Event] {
        guard elapsed > 0.0001 else { return [] }
        let elapsed = min(elapsed, 0.05)
        var events: [Event] = []
        let start = position
        let wasHolding = isHolding

        if !wasHolding {
            velocity.y -= Self.gravity * elapsed
            events += drive(input, elapsed: elapsed, world: world)
            if simd_length(velocity) > Self.maximumSpeed * 2 { velocity *= Self.maximumSpeed * 2 / simd_length(velocity) }
            move(by: velocity * elapsed, head: input.head, world: world)
        }

        var correction = SIMD3<Float>.zero
        var contacts: Float = 0
        for index in hands.indices {
            guard let offset = input.hands[index] else {
                hands[index] = HandState()
                continue
            }
            let (needed, event) = place(index, target: position + clamp(offset, around: input.head), head: position + input.head, world: world)
            if let needed {
                correction += needed
                contacts += 1
            }
            if let event { events.append(event) }
        }

        if contacts > 0 {
            if !wasHolding { history.removeAll() }
            correction /= contacts
            // Um erro do rastreamento não pode arremessar o jogador.
            let limit = Self.maximumSpeed * 1.6 * elapsed
            if simd_length(correction) > limit { correction *= limit / simd_length(correction) }
            velocity = .zero
            move(by: correction, head: input.head, world: world)
            history.append((position - start) / elapsed)
            if history.count > Self.historyLength { history.removeFirst() }
        } else if wasHolding {
            var launch = history.reduce(.zero, +) / Float(max(history.count, 1)) * Self.jumpMultiplier
            let speed = simd_length(launch)
            if speed > Self.maximumSpeed { launch *= Self.maximumSpeed / speed }
            if speed > 0.4 {
                velocity = launch
                events.append(.launched)
            }
            history.removeAll()
        }
        return events
    }

    /// Move a mão até o alvo. Devolve quanto o corpo precisa andar quando ela bate em algo.
    private mutating func place(
        _ index: Int, target: SIMD3<Float>, head: SIMD3<Float>, world: CollisionWorld
    ) -> (SIMD3<Float>?, Event?) {
        var hand = hands[index]
        defer { hands[index] = hand }
        if !hand.isTracked {
            // A mão reaparece sempre do lado de cá da parede.
            hand = HandState(position: world.sweep(from: head, to: target, radius: Self.handRadius).position, isTracked: true)
        }
        if hand.isTouching, world.nearest(to: target, within: Self.handRadius + Self.grip) != nil,
           simd_distance(hand.position, target) < Self.unstickDistance {
            // Presa: o ponto de apoio não muda até a mão se afastar da superfície. Sem esta folga,
            // o próprio corpo subindo soltava a mão no quadro seguinte.
            return (hand.position - target, nil)
        }
        let from = hand.position
        let result = world.sweep(from: from, to: target, radius: Self.handRadius)
        guard result.contact != nil else {
            hand.position = target
            hand.isTouching = false
            return (nil, nil)
        }
        if simd_distance(result.position, target) > Self.unstickDistance {
            hand.position = world.sweep(from: head, to: target, radius: Self.handRadius).position
            hand.isTouching = false
            return (nil, nil)
        }
        let event: Event? = hand.isTouching ? nil : .handTouched(index, speed: simd_distance(from, target))
        hand.position = result.position
        hand.isTouching = true
        return (result.position - target, event)
    }

    private func clamp(_ offset: SIMD3<Float>, around head: SIMD3<Float>) -> SIMD3<Float> {
        let arm = offset - head
        let length = simd_length(arm)
        return length > Self.armLength ? head + arm * (Self.armLength / length) : offset
    }

    /// Movimento sem mãos: analógico, toque mantido e salto, inclusive na parede.
    private mutating func drive(_ input: Input, elapsed: Float, world: CollisionWorld) -> [Event] {
        let isDriven = simd_length(input.drive) > 0.1
        let flat = SIMD3(velocity.x, 0, velocity.z)
        if isDriven {
            let change = (input.drive - flat) * min(elapsed * (isGrounded ? 9 : 2), 1)
            velocity += SIMD3(change.x, 0, change.z)
        } else if isGrounded {
            let change = flat * (1 - exp(-4 * elapsed))
            velocity -= change
        }
        guard input.isJumping else { return [] }
        if isGrounded {
            velocity.y = 5
            isGrounded = false
            return [.jumped]
        }
        if let wall = world.nearest(to: position + input.head, within: 0.75), wall.normal.y < 0.6 {
            velocity = wall.normal * 2.6 + input.drive * 0.5 + SIMD3(0, 5, 0)
            return [.jumped]
        }
        return []
    }

    /// Cabeça e corpo são duas esferas que deslizam pelas superfícies.
    private mutating func move(by travel: SIMD3<Float>, head: SIMD3<Float>, world: CollisionWorld) {
        isGrounded = false
        let count = max(Int((simd_length(travel) / 0.09).rounded(.up)), 1)
        for _ in 0..<count {
            position += travel / Float(count)
            for _ in 0..<3 {
                var hasMoved = false
                for (offset, radius) in [
                    (head, Self.headRadius), (head - SIMD3(0, Self.bodyDrop, 0), Self.bodyRadius)
                ] {
                    guard let contact = world.nearest(to: position + offset, within: radius) else { continue }
                    position += contact.normal * (radius - contact.distance)
                    hasMoved = hasMoved || radius - contact.distance > 0.001
                    if contact.normal.y > 0.5 { isGrounded = true }
                    let into = simd_dot(velocity, contact.normal)
                    if into < 0 { velocity -= contact.normal * into }
                }
                if !hasMoved { break }
            }
        }
    }
}
