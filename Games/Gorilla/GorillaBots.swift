import Foundation
import simd

/// Pontos onde dá para andar, achados na própria malha do mapa. Funciona com qualquer mapa carregado.
struct NavGraph {
    static let spacing: Float = 1.5
    /// Altura dos pontos acima do chão.
    static let lift: Float = 0.6
    private static let maximumStep: Float = 1.6
    static let unreachable = Int32.max

    private(set) var nodes: [SIMD3<Float>] = []
    private(set) var links: [[Int]] = []
    /// Tamanho de cada área separada do mapa, da maior para a menor.
    private(set) var pieces: [Int] = []
    /// Chão quase plano embaixo: serve para nascer. Em uma ladeira o jogador escorregaria.
    private(set) var isLevel: [Bool] = []

    init(world: CollisionWorld) {
        struct Column: Hashable { var x: Int, z: Int }
        var points: [SIMD3<Float>] = []
        var columns: [Column: [Int]] = [:]
        let first = (world.low / Self.spacing).rounded(.up)
        let last = (world.high / Self.spacing).rounded(.down)
        guard first.x <= last.x, first.z <= last.z else { return }
        for x in Int(first.x)...Int(last.x) {
            for z in Int(first.z)...Int(last.z) {
                let place = SIMD2(Float(x), Float(z)) * Self.spacing
                for floor in world.floors(x: place.x, z: place.y) {
                    let point = SIMD3(place.x, floor + Self.lift, place.y)
                    guard world.nearest(to: point, within: 0.3) == nil else { continue }
                    columns[Column(x: x, z: z), default: []].append(points.count)
                    points.append(point)
                }
            }
        }
        var edges = [[Int]](repeating: [], count: points.count)
        for (column, members) in columns {
            // Metade dos vizinhos basta: cada ligação vale nos dois sentidos.
            for (dx, dz) in [(1, 0), (0, 1), (1, 1), (1, -1)] {
                for other in columns[Column(x: column.x + dx, z: column.z + dz)] ?? [] {
                    for member in members where abs(points[member].y - points[other].y) <= Self.maximumStep {
                        guard world.isClear(from: points[member], to: points[other], radius: 0.25, step: 0.3) else { continue }
                        edges[member].append(other)
                        edges[other].append(member)
                    }
                }
            }
        }

        // Fica só a área jogável: a que contém a origem ou, se ela for pequena, a maior.
        var group = [Int](repeating: -1, count: points.count)
        var groups: [[Int]] = []
        for start in points.indices where group[start] < 0 {
            var members = [start]
            group[start] = groups.count
            var cursor = 0
            while cursor < members.count {
                for next in edges[members[cursor]] where group[next] < 0 {
                    group[next] = groups.count
                    members.append(next)
                }
                cursor += 1
            }
            groups.append(members)
        }
        guard let largest = groups.max(by: { $0.count < $1.count }),
              let center = points.indices.min(by: { simd_length(points[$0]) < simd_length(points[$1]) }) else { return }
        pieces = groups.map(\.count).sorted(by: >)
        let home = groups[group[center]]
        let chosen = (home.count * 10 >= largest.count * 3 ? home : largest).sorted()
        var renamed = [Int](repeating: -1, count: points.count)
        for (index, member) in chosen.enumerated() { renamed[member] = index }
        nodes = chosen.map { points[$0] }
        isLevel = nodes.map { node in
            let around: [SIMD3<Float>] = [.zero, SIMD3(0.4, 0, 0), SIMD3(-0.4, 0, 0), SIMD3(0, 0, 0.4), SIMD3(0, 0, -0.4)]
            return around.allSatisfy { offset in
                let floors = world.floors(x: node.x + offset.x, z: node.z + offset.z)
                return floors.contains { abs($0 + Self.lift - node.y) < 0.2 }
            }
        }
        // A ordem do dicionário varia: ordenar mantém as partidas repetíveis.
        links = chosen.map { member in edges[member].map { renamed[$0] }.sorted() }
    }

    func nearestNode(to point: SIMD3<Float>) -> Int {
        // A diferença de altura pesa mais, para não escolher o andar errado.
        func cost(_ node: SIMD3<Float>) -> Float {
            let gap = (node - point) * SIMD3(1, 1.8, 1)
            return simd_length_squared(gap)
        }
        return nodes.indices.min { cost(nodes[$0]) < cost(nodes[$1]) } ?? 0
    }

    /// Passos de cada ponto até a origem mais próxima.
    func distances(from sources: [Int]) -> [Int32] {
        var result = [Int32](repeating: Self.unreachable, count: nodes.count)
        var queue = sources
        for source in sources { result[source] = 0 }
        var cursor = 0
        while cursor < queue.count {
            let node = queue[cursor]
            cursor += 1
            for next in links[node] where result[next] == Self.unreachable {
                result[next] = result[node] + 1
                queue.append(next)
            }
        }
        return result
    }

    /// Pontos de nascimento espalhados: cada um é o mais longe dos anteriores, começando perto da origem.
    func spawns(count: Int) -> [Int] {
        guard !nodes.isEmpty else { return [] }
        let open = nodes.indices.filter { links[$0].count >= 4 && isLevel[$0] }
        let home = SIMD3<Float>(0, Self.lift, 0)
        var chosen = [open.min { simd_distance(nodes[$0], home) < simd_distance(nodes[$1], home) } ?? nearestNode(to: home)]
        while chosen.count < count {
            let field = distances(from: chosen)
            // Longe, mas sem mandar todos para os cantos do mapa.
            let reach = nodes.indices.map { min(field[$0], 9) }
            let best = open.max { reach[$0] < reach[$1] } ?? chosen[0]
            chosen.append(best)
        }
        return chosen
    }
}

/// Um gorila controlado pelo app: caça quando está em lava e foge quando está livre.
struct GorillaBot {
    static let hunterSpeed: Float = 4.2
    static let runnerSpeed: Float = 3.7

    private(set) var node: Int
    private var next: Int
    private var progress: Float = 1
    /// No chão, abaixo do corpo.
    private(set) var position: SIMD3<Float>
    private(set) var yaw: Float = 0
    private(set) var speed: Float = 0
    /// Altura do pulo entre dois pontos.
    private(set) var lift: Float = 0
    private let pace: Float

    init(node: Int, nav: NavGraph, pace: Float) {
        self.node = node
        next = node
        self.pace = pace
        position = nav.nodes[node] - SIMD3(0, NavGraph.lift, 0)
    }

    /// `threat` é a distância até quem pega; `prey`, até quem está livre.
    mutating func update(
        elapsed: Float, isHunter: Bool, threat: [Int32], prey: [Int32], nav: NavGraph, generator: inout SeededGenerator
    ) {
        let wanted = (isHunter ? Self.hunterSpeed : Self.runnerSpeed) * pace
        speed += (wanted - speed) * min(elapsed * 5, 1)
        if progress >= 1 {
            node = next
            next = choose(isHunter: isHunter, threat: threat, prey: prey, nav: nav, generator: &generator)
            progress = 0
        }
        let from = nav.nodes[node] - SIMD3(0, NavGraph.lift, 0)
        let to = nav.nodes[next] - SIMD3(0, NavGraph.lift, 0)
        let length = simd_distance(from, to)
        guard length > 0.01 else {
            progress = 1
            speed *= 1 - min(elapsed * 8, 1)
            return
        }
        progress = min(progress + speed * elapsed / length, 1)
        position = from + (to - from) * progress
        lift = sin(progress * .pi) * (0.05 + 0.4 * abs(to.y - from.y))
        let goal = atan2(from.x - to.x, from.z - to.z)
        var turn = goal - yaw
        turn -= (turn / (2 * .pi)).rounded() * 2 * .pi
        yaw += turn * min(elapsed * 9, 1)
    }

    mutating func rest(elapsed: Float) {
        speed *= 1 - min(elapsed * 8, 1)
        lift *= 1 - min(elapsed * 8, 1)
    }

    private func choose(
        isHunter: Bool, threat: [Int32], prey: [Int32], nav: NavGraph, generator: inout SeededGenerator
    ) -> Int {
        let options = nav.links[node]
        guard !options.isEmpty else { return node }
        let forward = SIMD3(-sin(yaw), 0, -cos(yaw))
        var best = options[0]
        var bestScore = -Float.infinity
        for option in options {
            var score = Float.random(in: 0..<0.9, using: &generator)
            let step = nav.nodes[option] - nav.nodes[node]
            score += simd_dot(simd_normalize(step), forward) * 0.8
            if isHunter {
                if prey[option] != NavGraph.unreachable { score -= Float(prey[option]) * 3 }
            } else if threat[node] < 9 {
                if threat[option] != NavGraph.unreachable { score += Float(threat[option]) * 3 }
                // Becos sem saída viram armadilha.
                score += Float(min(nav.links[option].count, 6)) * 0.25
            }
            if score > bestScore {
                bestScore = score
                best = option
            }
        }
        return best
    }
}
