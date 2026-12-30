import Foundation

/// Gerador determinístico (SplitMix64): a mesma semente repete a mesma pista.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Regras do Neon Runner, sem nenhuma dependência visual.
struct RunnerGame {
    enum Phase: Equatable {
        case countdown, running, over
    }

    enum ItemKind: Equatable {
        /// Baixo: dá para pular.
        case barrier
        /// Alto: é preciso trocar de faixa.
        case wall
        case crystal
    }

    enum Event: Equatable {
        case started, jumped, collected, crashed
    }

    struct Item: Identifiable, Equatable {
        var id: Int
        var kind: ItemKind
        var lane: Int
        /// Metros desde a largada.
        var distance: Float
    }

    static let laneWidth: Float = 2
    static let visibleDistance: Float = 130
    private static let gravity: Float = 22
    private static let jumpSpeed: Float = 8.4

    private(set) var phase = Phase.countdown
    private(set) var countdown: Float = 3
    private(set) var lane = 0
    /// Posição lateral em metros, que desliza até a faixa.
    private(set) var offset: Float = 0
    private(set) var height: Float = 0
    private(set) var distance: Float = 0
    private(set) var speed: Float = 11
    private(set) var crystals = 0
    private(set) var items: [Item] = []

    private var verticalSpeed: Float = 0
    private var nextRow: Float = 32
    private var nextID = 0
    private var generator: SeededGenerator

    init(seed: UInt64 = .random(in: .min ... .max)) {
        generator = SeededGenerator(seed: seed)
        fillTrack()
    }

    var score: Int { Int(distance) + crystals * 25 }
    var isGrounded: Bool { height <= 0 && verticalSpeed <= 0 }

    mutating func update(elapsed: Float, move: Int, jump: Bool) -> [Event] {
        var events: [Event] = []
        switch phase {
        case .over:
            return events
        case .countdown:
            countdown -= elapsed
            if countdown <= 0 {
                phase = .running
                events.append(.started)
            }
            return events
        case .running:
            break
        }

        lane = min(max(lane + move, -1), 1)
        let goal = Float(lane) * Self.laneWidth
        offset += (goal - offset) * min(elapsed * 11, 1)

        if jump, isGrounded {
            verticalSpeed = Self.jumpSpeed
            events.append(.jumped)
        }
        height += verticalSpeed * elapsed
        verticalSpeed -= Self.gravity * elapsed
        if height <= 0 {
            height = 0
            verticalSpeed = 0
        }

        let previous = distance
        speed = min(speed + elapsed * 0.22, 27)
        distance += speed * elapsed
        events += collide(from: previous, to: distance)
        items.removeAll { $0.distance < distance - 6 }
        fillTrack()
        return events
    }

    /// Verifica todo o trecho percorrido no quadro: em alta velocidade nada é atravessado.
    private mutating func collide(from start: Float, to end: Float) -> [Event] {
        var events: [Event] = []
        var collected: Set<Int> = []
        for item in items where item.distance >= start - 0.4 && item.distance <= end + 0.4 {
            guard abs(offset - Float(item.lane) * Self.laneWidth) < 1.15 else { continue }
            switch item.kind {
            case .crystal where height < 1.4:
                collected.insert(item.id)
                crystals += 1
                events.append(.collected)
            case .wall, .barrier where height < 0.75:
                phase = .over
                events.append(.crashed)
                return events
            default:
                break
            }
        }
        items.removeAll { collected.contains($0.id) }
        return events
    }

    private mutating func fillTrack() {
        while nextRow < distance + Self.visibleDistance {
            addRow(at: nextRow)
            // O espaço cresce com a velocidade para manter o tempo de reação.
            nextRow += max(13, speed * 1.05) + Float.random(in: 0...5, using: &generator)
        }
    }

    /// Cada fileira deixa pelo menos uma faixa livre.
    private mutating func addRow(at distance: Float) {
        let free = Int.random(in: -1...1, using: &generator)
        for lane in -1...1 where lane != free {
            let roll = Float.random(in: 0...1, using: &generator)
            if roll < 0.36 {
                add(.wall, lane: lane, at: distance)
            } else if roll < 0.72 {
                add(.barrier, lane: lane, at: distance)
            }
        }
        if Float.random(in: 0...1, using: &generator) < 0.6 {
            for step in 0..<3 {
                add(.crystal, lane: free, at: distance + Float(step) * 1.8)
            }
        }
    }

    private mutating func add(_ kind: ItemKind, lane: Int, at distance: Float) {
        items.append(Item(id: nextID, kind: kind, lane: lane, distance: distance))
        nextID += 1
    }
}
