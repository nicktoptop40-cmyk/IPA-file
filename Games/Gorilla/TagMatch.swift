/// Regras do pega-pega: um começa em lava, quem é pego passa a pegar. São três rounds, um por mapa.
struct TagMatch {
    static let roundCount = 3
    static let roundLength: Float = 90
    static let countdownLength: Float = 4
    static let resultLength: Float = 6
    /// Quem acabou de ser pego espera antes de pegar alguém.
    static let tagDelay: Float = 1.5
    static let tagPoints = 15
    static let survivorPoints = 30

    enum Phase: Equatable { case countdown, playing, result, finished }

    enum Event: Equatable {
        case started, tagged(by: Int, victim: Int), roundEnded(survivors: Int), nextRound, finished
    }

    struct Player: Equatable {
        var isInfected = false
        var points = 0
        var tags = 0
        fileprivate(set) var survival: Float = 0
        fileprivate(set) var delay: Float = 0
    }

    private(set) var phase = Phase.countdown
    private(set) var clock = countdownLength
    private(set) var round = 1
    private(set) var players: [Player]
    private var generator: SeededGenerator
    private var firstInfected = -1

    /// O jogador humano é o índice 0.
    init(playerCount: Int, seed: UInt64) {
        players = Array(repeating: Player(), count: max(playerCount, 2))
        generator = SeededGenerator(seed: seed)
        chooseInfected()
    }

    var freeCount: Int { players.filter { !$0.isInfected }.count }

    /// Colocação de um jogador, a partir de 1.
    func rank(of index: Int) -> Int {
        1 + players.filter { $0.points > players[index].points }.count
    }

    /// `touches` são pares de quem encostou em quem neste quadro.
    mutating func update(elapsed: Float, touches: [(Int, Int)]) -> [Event] {
        guard phase != .finished else { return [] }
        clock -= elapsed
        switch phase {
        case .countdown:
            guard clock <= 0 else { return [] }
            phase = .playing
            clock = Self.roundLength
            return [.started]
        case .playing:
            return play(elapsed: elapsed, touches: touches)
        case .result:
            guard clock <= 0 else { return [] }
            if round == Self.roundCount {
                phase = .finished
                return [.finished]
            }
            round += 1
            phase = .countdown
            clock = Self.countdownLength
            chooseInfected()
            return [.nextRound]
        case .finished:
            return []
        }
    }

    private mutating func play(elapsed: Float, touches: [(Int, Int)]) -> [Event] {
        var events: [Event] = []
        for index in players.indices {
            players[index].delay = max(players[index].delay - elapsed, 0)
            guard !players[index].isInfected else { continue }
            // Um ponto por segundo livre.
            let before = Int(players[index].survival)
            players[index].survival += elapsed
            players[index].points += Int(players[index].survival) - before
        }
        for (tagger, victim) in touches where players.indices.contains(tagger) && players.indices.contains(victim) {
            guard players[tagger].isInfected, players[tagger].delay == 0, !players[victim].isInfected else { continue }
            players[victim].isInfected = true
            players[victim].delay = Self.tagDelay
            players[tagger].tags += 1
            players[tagger].points += Self.tagPoints
            events.append(.tagged(by: tagger, victim: victim))
        }
        if clock <= 0 || freeCount == 0 {
            for index in players.indices where !players[index].isInfected { players[index].points += Self.survivorPoints }
            phase = .result
            clock = Self.resultLength
            events.append(.roundEnded(survivors: freeCount))
        }
        return events
    }

    /// Sorteia quem começa, sem repetir o do round anterior.
    private mutating func chooseInfected() {
        let candidates = players.indices.filter { $0 != firstInfected }
        firstInfected = candidates.randomElement(using: &generator) ?? 0
        for index in players.indices {
            players[index].isInfected = index == firstInfected
            players[index].delay = 0
        }
    }
}
