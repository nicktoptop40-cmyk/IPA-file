import SceneKit

/// Triângulos do mapa em uma grade, para achar rápido o que está perto de uma mão ou do corpo.
final class CollisionWorld {
    struct Triangle {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>

        var normal: SIMD3<Float> {
            let cross = simd_cross(b - a, c - a)
            let length = simd_length(cross)
            return length > 0.0000001 ? cross / length : SIMD3(0, 1, 0)
        }
    }

    struct Contact {
        var point: SIMD3<Float>
        /// Da superfície para o centro da esfera.
        var normal: SIMD3<Float>
        var distance: Float
    }

    private static let cell: Float = 1.5

    let triangles: [Triangle]
    let low: SIMD3<Float>
    let high: SIMD3<Float>
    private let size: SIMD3<Int>
    /// Início de cada célula em `items`; a posição seguinte marca o fim.
    private let starts: [Int32]
    private let items: [Int32]

    init(triangles: [Triangle]) {
        self.triangles = triangles
        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        for triangle in triangles {
            low = simd_min(low, simd_min(triangle.a, simd_min(triangle.b, triangle.c)))
            high = simd_max(high, simd_max(triangle.a, simd_max(triangle.b, triangle.c)))
        }
        if triangles.isEmpty { (low, high) = (.zero, .zero) }
        self.low = low
        self.high = high
        let extent = (high - low) / CollisionWorld.cell
        let size = SIMD3(Int(extent.x) + 1, Int(extent.y) + 1, Int(extent.z) + 1)
        self.size = size

        func range(_ triangle: Triangle) -> (SIMD3<Int>, SIMD3<Int>) {
            let first = (simd_min(triangle.a, simd_min(triangle.b, triangle.c)) - low) / CollisionWorld.cell
            let last = (simd_max(triangle.a, simd_max(triangle.b, triangle.c)) - low) / CollisionWorld.cell
            return (
                SIMD3(Int(first.x), Int(first.y), Int(first.z)),
                SIMD3(min(Int(last.x), size.x - 1), min(Int(last.y), size.y - 1), min(Int(last.z), size.z - 1))
            )
        }
        func visit(_ triangle: Triangle, _ body: (Int) -> Void) {
            let (first, last) = range(triangle)
            for x in first.x...last.x {
                for y in first.y...last.y {
                    for z in first.z...last.z { body((x * size.y + y) * size.z + z) }
                }
            }
        }
        var counts = [Int32](repeating: 0, count: size.x * size.y * size.z + 1)
        for triangle in triangles { visit(triangle) { counts[$0 + 1] += 1 } }
        for index in 1..<counts.count { counts[index] += counts[index - 1] }
        var cursor = counts
        var items = [Int32](repeating: 0, count: Int(counts[counts.count - 1]))
        for (index, triangle) in triangles.enumerated() {
            visit(triangle) { cell in
                items[Int(cursor[cell])] = Int32(index)
                cursor[cell] += 1
            }
        }
        starts = counts
        self.items = items
    }

    /// Superfície mais próxima dentro do raio.
    func nearest(to point: SIMD3<Float>, within radius: Float) -> Contact? {
        let first = (point - radius - low) / CollisionWorld.cell
        let last = (point + radius - low) / CollisionWorld.cell
        guard last.x >= 0, last.y >= 0, last.z >= 0,
              first.x < Float(size.x), first.y < Float(size.y), first.z < Float(size.z) else { return nil }
        var best = radius * radius
        var found: SIMD3<Float>?
        var owner = 0
        for x in max(Int(first.x), 0)...min(Int(last.x), size.x - 1) {
            for y in max(Int(first.y), 0)...min(Int(last.y), size.y - 1) {
                for z in max(Int(first.z), 0)...min(Int(last.z), size.z - 1) {
                    let cell = (x * size.y + y) * size.z + z
                    for slot in Int(starts[cell])..<Int(starts[cell + 1]) {
                        let index = Int(items[slot])
                        let candidate = CollisionWorld.closest(on: triangles[index], to: point)
                        let distance = simd_length_squared(point - candidate)
                        if distance < best {
                            best = distance
                            found = candidate
                            owner = index
                        }
                    }
                }
            }
        }
        guard let found else { return nil }
        let distance = best.squareRoot()
        let normal = distance > 0.0001 ? (point - found) / distance : triangles[owner].normal
        return Contact(point: found, normal: normal, distance: distance)
    }

    /// Leva uma esfera até o destino e para antes da primeira superfície.
    func sweep(from start: SIMD3<Float>, to end: SIMD3<Float>, radius: Float, step: Float? = nil) -> (position: SIMD3<Float>, contact: Contact?) {
        let travel = end - start
        let count = max(Int((simd_length(travel) / (step ?? radius * 0.5)).rounded(.up)), 1)
        var last = start
        for index in 1...count {
            let point = start + travel * (Float(index) / Float(count))
            if let contact = nearest(to: point, within: radius) { return (last, contact) }
            last = point
        }
        return (end, nil)
    }

    func isClear(from start: SIMD3<Float>, to end: SIMD3<Float>, radius: Float, step: Float) -> Bool {
        sweep(from: start, to: end, radius: radius, step: step).contact == nil
    }

    /// Alturas de todos os pisos na vertical de um ponto, da mais baixa para a mais alta.
    func floors(x: Float, z: Float) -> [Float] {
        let column = SIMD2((x - low.x) / CollisionWorld.cell, (z - low.z) / CollisionWorld.cell)
        guard column.x >= 0, column.y >= 0, Int(column.x) < size.x, Int(column.y) < size.z else { return [] }
        var heights: [Float] = []
        for y in 0..<size.y {
            let cell = (Int(column.x) * size.y + y) * size.z + Int(column.y)
            for slot in Int(starts[cell])..<Int(starts[cell + 1]) {
                let triangle = triangles[Int(items[slot])]
                guard let height = CollisionWorld.height(of: triangle, x: x, z: z), triangle.normal.y > 0.55 else { continue }
                heights.append(height)
            }
        }
        heights.sort()
        var merged: [Float] = []
        for height in heights {
            if let last = merged.last, height - last < 0.3 { merged[merged.count - 1] = height } else { merged.append(height) }
        }
        return merged
    }

    private static func height(of triangle: Triangle, x: Float, z: Float) -> Float? {
        let (a, b, c) = (triangle.a, triangle.b, triangle.c)
        let area = (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
        guard abs(area) > 0.0000001 else { return nil }
        let u = ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / area
        let v = ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / area
        guard u >= -0.0001, v >= -0.0001, u + v <= 1.0001 else { return nil }
        return u * a.y + v * b.y + (1 - u - v) * c.y
    }

    /// Ponto do triângulo mais próximo, pelas regiões de Voronoi.
    static func closest(on triangle: Triangle, to p: SIMD3<Float>) -> SIMD3<Float> {
        let (a, b, c) = (triangle.a, triangle.b, triangle.c)
        let ab = b - a
        let ac = c - a
        let ap = p - a
        let d1 = simd_dot(ab, ap)
        let d2 = simd_dot(ac, ap)
        if d1 <= 0, d2 <= 0 { return a }
        let bp = p - b
        let d3 = simd_dot(ab, bp)
        let d4 = simd_dot(ac, bp)
        if d3 >= 0, d4 <= d3 { return b }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 { return a + ab * (d1 / (d1 - d3)) }
        let cp = p - c
        let d5 = simd_dot(ab, cp)
        let d6 = simd_dot(ac, cp)
        if d6 >= 0, d5 <= d6 { return c }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 { return a + ac * (d2 / (d2 - d6)) }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 {
            return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
        }
        let total = va + vb + vc
        guard abs(total) > 0.0000000001 else { return a }
        return a + ab * (vb / total) + ac * (vc / total)
    }
}

extension CollisionWorld {
    /// Lê as malhas de um modelo. Peças com nome `Deco` são só visuais.
    @MainActor
    convenience init(node root: SCNNode) {
        var triangles: [Triangle] = []
        func read(_ node: SCNNode) {
            if node.name?.hasPrefix("Deco") == true { return }
            if let geometry = node.geometry {
                CollisionWorld.append(geometry, transform: node.simdWorldTransform, to: &triangles)
            }
            node.childNodes.forEach(read)
        }
        read(root)
        self.init(triangles: triangles)
    }

    /// Malhas do USD podem trazer índices separados para posição, normal e textura. Só o primeiro canal é a posição.
    /// `header` é o trecho inicial, com as quantidades de vértices de cada polígono.
    static func vertexIndices(_ raw: [Int], header: Int, channels: Int, isInterleaved: Bool) -> [Int] {
        guard channels > 1, raw.count > header else { return raw }
        let body = raw[header...]
        let count = body.count / channels
        let first = isInterleaved
            ? stride(from: body.startIndex, to: body.startIndex + count * channels, by: channels).map { body[$0] }
            : Array(body.prefix(count))
        return raw[..<header] + first
    }

    private static func append(_ geometry: SCNGeometry, transform: simd_float4x4, to triangles: inout [Triangle]) {
        guard let source = geometry.sources(for: .vertex).first, source.usesFloatComponents,
              source.bytesPerComponent == 4, source.componentsPerVector >= 3 else { return }
        let points: [SIMD3<Float>] = source.data.withUnsafeBytes { raw in
            (0..<source.vectorCount).map { index in
                let start = source.dataOffset + index * source.dataStride
                let point = SIMD4(
                    raw.loadUnaligned(fromByteOffset: start, as: Float.self),
                    raw.loadUnaligned(fromByteOffset: start + 4, as: Float.self),
                    raw.loadUnaligned(fromByteOffset: start + 8, as: Float.self), 1
                )
                let world = transform * point
                return SIMD3(world.x, world.y, world.z)
            }
        }
        func add(_ a: Int, _ b: Int, _ c: Int) {
            guard max(a, b, c) < points.count else { return }
            let triangle = Triangle(a: points[a], b: points[b], c: points[c])
            if simd_length_squared(simd_cross(triangle.b - triangle.a, triangle.c - triangle.a)) > 0.00000000001 {
                triangles.append(triangle)
            }
        }
        for element in geometry.elements {
            let width = element.bytesPerIndex
            let raw: [Int] = element.data.withUnsafeBytes { raw in
                (0..<(raw.count / max(width, 1))).map { index in
                    switch width {
                    case 1: Int(raw[index])
                    case 2: Int(raw.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self))
                    default: Int(raw.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self))
                    }
                }
            }
            let isPolygon = element.primitiveType == .polygon
            let indices = vertexIndices(
                raw, header: isPolygon ? element.primitiveCount : 0, channels: element.indicesChannelCount,
                isInterleaved: element.hasInterleavedIndicesChannels
            )
            switch element.primitiveType {
            case .triangles:
                for start in stride(from: 0, to: min(element.primitiveCount * 3, indices.count - 2), by: 3) {
                    add(indices[start], indices[start + 1], indices[start + 2])
                }
            case .triangleStrip:
                for start in 0..<max(min(element.primitiveCount, indices.count - 2), 0) {
                    let isOdd = start % 2 == 1
                    add(indices[start], indices[start + (isOdd ? 2 : 1)], indices[start + (isOdd ? 1 : 2)])
                }
            case .polygon:
                // Primeiro vêm as quantidades de vértices, depois os índices.
                var cursor = element.primitiveCount
                for polygon in 0..<min(element.primitiveCount, indices.count) {
                    let count = indices[polygon]
                    guard count >= 3, cursor + count <= indices.count else { break }
                    for corner in 1..<(count - 1) {
                        add(indices[cursor], indices[cursor + corner], indices[cursor + corner + 1])
                    }
                    cursor += count
                }
            default: break
            }
        }
    }
}
