import CoreVideo
import Foundation
import simd

/// Miniatura da foto: brilho e cor em uma grade pequena, para caber em menos de um milissegundo.
struct ImageGrid {
    static let width = 160

    var width: Int
    var height: Int
    var luma: [Float]
    /// Cor sem brilho (Cb, Cr), já no índice do histograma.
    var tone: [UInt16]
    var time: TimeInterval

    init(width: Int, height: Int, luma: [Float], tone: [UInt16], time: TimeInterval) {
        self.width = width
        self.height = height
        self.luma = luma
        self.tone = tone
        self.time = time
    }

    /// Lê direto os planos 420 da câmera, sem converter a imagem.
    init?(_ buffer: CVPixelBuffer, time: TimeInterval) {
        guard CVPixelBufferGetPlaneCount(buffer) == 2, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let light = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self),
              let color = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let size = (width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        let step = size.width / Self.width
        guard step >= 2 else { return nil }
        let (lightRow, colorRow) = (CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
        width = Self.width
        height = size.height / step
        self.time = time
        luma = [Float](repeating: 0, count: width * height)
        tone = [UInt16](repeating: 0, count: width * height)
        let (near, far) = (step / 4, step * 3 / 4)
        for y in 0..<height {
            let top = light + (y * step + near) * lightRow
            let bottom = light + (y * step + far) * lightRow
            let chroma = color + (y * step + step / 2) / 2 * colorRow
            for x in 0..<width {
                let column = x * step
                let sum = Int(top[column + near]) + Int(top[column + far]) + Int(bottom[column + near]) + Int(bottom[column + far])
                let pair = (column + step / 2) / 2 * 2
                luma[y * width + x] = Float(sum) / 4
                tone[y * width + x] = Self.bin(cb: chroma[pair], cr: chroma[pair + 1])
            }
        }
    }

    static func bin(cb: UInt8, cr: UInt8) -> UInt16 { UInt16(cb >> 2) << 6 | UInt16(cr >> 2) }
}

/// A cor da mão de quem usa, aprendida ao vivo contra a cor do que está em volta.
/// Serve para qualquer tom de pele e para luvas: nada vem definido de fábrica.
struct ColorModel {
    private var hand = [Float](repeating: 0, count: 4096)
    private var other = [Float](repeating: 0, count: 4096)

    /// Fotos antigas perdem peso, para acompanhar a luz da sala.
    mutating func learn(hand inside: [UInt16], other outside: [UInt16]) {
        guard !inside.isEmpty, !outside.isEmpty else { return }
        for index in hand.indices {
            hand[index] *= 0.85
            other[index] *= 0.85
        }
        Self.add(inside, to: &hand)
        Self.add(outside, to: &other)
    }

    /// Cada amostra pinta também os tons vizinhos: o sensor tem ruído.
    private static func add(_ tones: [UInt16], to table: inout [Float]) {
        let weight = 1 / Float(tones.count)
        for tone in tones {
            let (cb, cr) = (Int(tone >> 6), Int(tone & 63))
            for (x, y, part) in [(0, 0, Float(0.4)), (1, 0, 0.15), (-1, 0, 0.15), (0, 1, 0.15), (0, -1, 0.15)] {
                let (u, v) = (cb + x, cr + y)
                if (0..<64).contains(u), (0..<64).contains(v) { table[u << 6 | v] += weight * part }
            }
        }
    }

    /// Chance, de 0 a 1, de este tom ser da mão. Meio quando nunca foi visto.
    func likelihood(_ tone: UInt16) -> Float {
        let (a, b) = (hand[Int(tone)], other[Int(tone)])
        return (a + 0.0005) / (a + b + 0.001)
    }
}

/// Quanto a mão andou na imagem desde a foto em que o MediaPipe a viu.
struct ColorMotion: Equatable {
    var anchorTime: TimeInterval
    var time: TimeInterval
    /// Fração da largura e da altura da imagem, com Y para baixo.
    var shift: SIMD2<Float>
    var confidence: Float
}

/// Rastreia por cor entre as respostas do MediaPipe.
///
/// O modelo leva algumas dezenas de milissegundos e vê parte das fotos. Aqui cada foto é medida: a cor diz quais
/// pontos são mão, e a comparação com a foto da última resposta diz quanto eles andaram. O atraso do modelo some,
/// a mão ganha posições novas a cada foto, e um borrão rápido não a derruba.
/// Use sempre na mesma fila.
final class ColorTracker {
    private struct Cell {
        var x: Int
        var y: Int
        var luma: Float
        var weight: Float
    }

    private struct Blob {
        var cells: [Cell]
        var middle: SIMD2<Float>
        var motion: ColorMotion
        var speed = SIMD2<Float>.zero
    }

    /// Sem confirmação do modelo por este tempo, a mão é esquecida.
    static let patience: TimeInterval = 0.45
    static let minimumConfidence: Float = 0.45
    private static let reach = 7
    private static let maximumCells = 260

    private var model = ColorModel()
    private var history: [ImageGrid] = []
    private var blobs: [Int: Blob] = [:]
    private var nextID = 0

    var motions: [Int: ColorMotion] { blobs.mapValues(\.motion) }

    func track(_ grid: ImageGrid) {
        history.append(grid)
        if history.count > 10 { history.removeFirst() }
        for (id, blob) in blobs {
            guard grid.time - blob.motion.anchorTime < Self.patience else {
                blobs[id] = nil
                continue
            }
            var next = blob
            follow(&next, in: grid)
            blobs[id] = next
        }
    }

    /// Recebe as 21 articulações de cada mão, de 0 a 1 na foto de `time`, e devolve um número fixo para cada mão.
    func anchor(_ hands: [[SIMD2<Float>]], time: TimeInterval) -> [Int] {
        guard let first = history.lastIndex(where: { abs($0.time - time) < 0.002 }) else { return hands.map { _ in -1 } }
        let grid = history[first]
        let size = SIMD2(Float(grid.width), Float(grid.height))
        var free = blobs
        return hands.map { points in
            let places = points.map { $0 * size }
            guard places.count == HandJoint.allCases.count else { return -1 }
            let middle = places.reduce(.zero, +) / Float(places.count)
            // A mesma mão é a que estava mais perto.
            let old = free.min { distance($0.value, middle, size) < distance($1.value, middle, size) }
            let isSame = old.map { distance($0.value, middle, size) < 24 } ?? false
            let id = isSame ? old!.key : nextID
            if !isSame { nextID += 1 }
            free[id] = nil
            guard var blob = makeBlob(places, middle: middle, grid: grid) else {
                blobs[id] = nil
                return -1
            }
            // Refaz o caminho pelas fotos que chegaram enquanto o modelo pensava.
            for later in history[(first + 1)...] { follow(&blob, in: later) }
            blobs[id] = blob
            return id
        }
    }

    private func distance(_ blob: Blob, _ point: SIMD2<Float>, _ size: SIMD2<Float>) -> Float {
        simd_distance(blob.middle + blob.motion.shift * size, point)
    }

    private func makeBlob(_ places: [SIMD2<Float>], middle: SIMD2<Float>, grid: ImageGrid) -> Blob? {
        let low = places.reduce(places[0]) { simd_min($0, $1) }
        let high = places.reduce(places[0]) { simd_max($0, $1) }
        let spread = max(simd_length(high - low), 1)
        // Um dedo tem perto de um décimo do tamanho da mão.
        let thick = max(spread * 0.075, 1)
        let margin = spread * 0.3
        let columns = max(Int(low.x - margin), 0)...max(min(Int(high.x + margin), grid.width - 1), 0)
        let rows = max(Int(low.y - margin), 0)...max(min(Int(high.y + margin), grid.height - 1), 0)
        guard columns.count > 3, rows.count > 3, columns.lowerBound < grid.width, rows.lowerBound < grid.height else { return nil }
        var bones = HandBones.parents.enumerated().dropFirst().map { (places[$0.element], places[$0.offset]) }
        // Duas linhas cruzam a palma, que nenhum osso cobre.
        for (a, b) in [(HandJoint.indexMCP, HandJoint.littleMCP), (.thumbCMC, .middleMCP)] {
            bones.append((places[a.rawValue], places[b.rawValue]))
        }
        var inside: [(x: Int, y: Int)] = []
        var outside: [UInt16] = []
        let stride = max(columns.count * rows.count / 2400 + 1, 1)
        for y in rows {
            for x in Swift.stride(from: columns.lowerBound + y % stride, through: columns.upperBound, by: stride) {
                let point = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                let gap = bones.reduce(Float.infinity) { min($0, Self.distance(point, $1.0, $1.1)) }
                if gap < thick { inside.append((x, y)) } else if gap > thick * 2.2 { outside.append(grid.tone[y * grid.width + x]) }
            }
        }
        guard inside.count > 12 else { return nil }
        model.learn(hand: inside.map { grid.tone[$0.y * grid.width + $0.x] }, other: outside)
        let skip = max(inside.count / Self.maximumCells, 1)
        let cells = Swift.stride(from: 0, to: inside.count, by: skip).map { index -> Cell in
            let (x, y) = inside[index]
            let place = y * grid.width + x
            return Cell(x: x, y: y, luma: grid.luma[place], weight: 0.15 + model.likelihood(grid.tone[place]))
        }
        return Blob(
            cells: cells, middle: middle, motion: ColorMotion(anchorTime: grid.time, time: grid.time, shift: .zero, confidence: 1)
        )
    }

    private static func distance(_ point: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let line = b - a
        let along = min(max(simd_dot(point - a, line) / max(simd_length_squared(line), 0.0001), 0), 1)
        return simd_distance(point, a + line * along)
    }

    /// Procura o deslocamento em que as mesmas células têm o mesmo brilho e continuam com cor de mão.
    private func follow(_ blob: inout Blob, in grid: ImageGrid) {
        let size = SIMD2(Float(grid.width), Float(grid.height))
        let elapsed = Float(grid.time - blob.motion.time)
        guard elapsed > 0 else { return }
        let last = blob.motion.shift * size
        let guess = last + blob.speed * min(elapsed, 0.05)
        var best = (x: Int(guess.x.rounded()), y: Int(guess.y.rounded()))
        var costs: [Int: Float] = [:]
        func cost(_ x: Int, _ y: Int) -> Float {
            let key = (y + 512) * 1024 + x + 512
            if let known = costs[key] { return known }
            let value = miss(blob.cells, x, y, grid)
            costs[key] = value
            return value
        }
        // Grade larga primeiro, depois os vizinhos, como quem ajusta o foco.
        let start = best
        for y in Swift.stride(from: -Self.reach, through: Self.reach, by: 2) {
            for x in Swift.stride(from: -Self.reach, through: Self.reach, by: 2)
            where cost(start.x + x, start.y + y) < cost(best.x, best.y) {
                best = (start.x + x, start.y + y)
            }
        }
        for _ in 0..<3 {
            let center = best
            for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
            where cost(center.x + x, center.y + y) < cost(best.x, best.y) {
                best = (center.x + x, center.y + y)
            }
            if best == center { break }
        }
        let here = cost(best.x, best.y)
        guard here.isFinite else {
            blob.motion.confidence = 0
            return
        }
        // Uma parábola pelos vizinhos acha a fração da célula.
        func fraction(_ before: Float, _ after: Float) -> Float {
            let bend = before - 2 * here + after
            guard bend.isFinite, bend > 0.01 else { return 0 }
            return min(max((before - after) / (2 * bend), -0.5), 0.5)
        }
        let fine = SIMD2(
            Float(best.x) + fraction(cost(best.x - 1, best.y), cost(best.x + 1, best.y)),
            Float(best.y) + fraction(cost(best.x, best.y - 1), cost(best.x, best.y + 1))
        )
        blob.speed += ((fine - last) / elapsed - blob.speed) * 0.6
        blob.motion.shift = fine / size
        blob.motion.time = grid.time
        blob.motion.confidence = min(max(1 - here / 60, 0), 1)
    }

    /// Diferença média de brilho, mais uma multa para células que não têm cor de mão.
    private func miss(_ cells: [Cell], _ dx: Int, _ dy: Int, _ grid: ImageGrid) -> Float {
        var total: Float = 0
        var weight: Float = 0
        var found = 0
        for cell in cells {
            let (x, y) = (cell.x + dx, cell.y + dy)
            guard x >= 0, y >= 0, x < grid.width, y < grid.height else { continue }
            let place = y * grid.width + x
            let change = min(abs(grid.luma[place] - cell.luma), 60)
            total += cell.weight * (change + 30 * (1 - model.likelihood(grid.tone[place])))
            weight += cell.weight
            found += 1
        }
        return found * 5 > cells.count * 3 ? total / weight : .infinity
    }
}
