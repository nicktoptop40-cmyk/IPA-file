import Foundation
import SceneKit
import simd

/// Malha contínua da mão, modelada no Blender e dobrada a cada quadro pelas 21 articulações.
/// Cada ponto segue até três ossos, então as juntas dobram como pele, sem emenda.
struct HandSkin {
    private struct Vertex {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var bones: SIMD3<UInt8>
        var shares: SIMD3<Float>
    }

    private let vertices: [Vertex]
    private let rest: [SIMD3<Float>]
    let indices: [UInt16]
    private(set) var positions: [SIMD3<Float>]
    private(set) var normals: [SIMD3<Float>]

    /// O arquivo traz a mão direita. A esquerda é o espelho dela.
    init?(_ hand: Hand) {
        guard let url = Bundle.main.url(forResource: "hand", withExtension: "bin"), let data = try? Data(contentsOf: url) else { return nil }
        self.init(data: data, hand: hand)
    }

    init?(data: Data, hand: Hand) {
        let joints = HandJoint.allCases.count
        guard data.count > 12, data.prefix(4) == Data("MAO1".utf8) else { return nil }
        func number<T>(_ offset: Int, _ type: T.Type) -> T { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) } }
        func point(_ offset: Int) -> SIMD3<Float> {
            SIMD3(number(offset, Float.self), number(offset + 4, Float.self), number(offset + 8, Float.self))
        }
        let (count, faces) = (Int(number(4, UInt32.self)), Int(number(8, UInt32.self)))
        let start = 12 + joints * 12
        let size = 28
        guard count > 0, count < 65_536, faces > 0, data.count == start + count * size + faces * 6 else { return nil }
        let mirror = SIMD3<Float>(hand == .left ? -1 : 1, 1, 1)
        rest = (0..<joints).map { point(12 + $0 * 12) * mirror }
        let places = (0..<count).map { point(start + $0 * size) * mirror }
        let first = start + count * size
        var triangles = (0..<(faces * 3)).map { number(first + $0 * 2, UInt16.self) }
        guard triangles.allSatisfy({ Int($0) < count }) else { return nil }
        // O espelho vira as faces do avesso.
        if hand == .left { for face in 0..<faces { triangles.swapAt(face * 3 + 1, face * 3 + 2) } }
        var sums = [SIMD3<Float>](repeating: .zero, count: count)
        for face in 0..<faces {
            let (a, b, c) = (Int(triangles[face * 3]), Int(triangles[face * 3 + 1]), Int(triangles[face * 3 + 2]))
            let normal = simd_cross(places[b] - places[a], places[c] - places[a])
            sums[a] += normal
            sums[b] += normal
            sums[c] += normal
        }
        vertices = (0..<count).map { index in
            let offset = start + index * size
            return Vertex(
                position: places[index], normal: simd_length(sums[index]) > 0 ? simd_normalize(sums[index]) : SIMD3(0, 0, 1),
                bones: SIMD3(data[data.startIndex + offset + 12], data[data.startIndex + offset + 13], data[data.startIndex + offset + 14]),
                shares: point(offset + 16)
            )
        }
        guard vertices.allSatisfy({ $0.bones.max() < UInt8(joints) }) else { return nil }
        indices = triangles
        positions = places
        normals = vertices.map(\.normal)
    }

    /// Leva a malha até as articulações. A grossura acompanha o tamanho da palma, e cada osso estica no próprio eixo.
    mutating func bend(to joints: [SIMD3<Float>]) {
        guard joints.count == rest.count, let old = Self.frame(rest), let new = Self.frame(joints) else { return }
        let palm = new * old.transpose
        let size = min(max(joints.distance(.wrist, .middleMCP) / rest.distance(.wrist, .middleMCP), 0.5), 2)
        var turns = [simd_float3x3](repeating: palm, count: rest.count)
        var moves = [simd_float4x4](repeating: matrix_identity_float4x4, count: rest.count)
        for bone in 1..<rest.count {
            let parent = HandBones.parents[bone]
            let (before, now) = (rest[bone] - rest[parent], joints[bone] - joints[parent])
            let (length, reach) = (simd_length(before), simd_length(now))
            // Cada osso herda o giro do anterior: o dedo dobra sem torcer.
            var turn = turns[parent]
            let axis = before / length
            if reach > 0.002 { turn = simd_float3x3(Self.swing(from: turn * axis, to: now / reach)) * turn }
            turns[bone] = turn
            let stretch = min(max(reach / length, size * 0.6), size * 1.5) - size
            let along = simd_float3x3(columns: (axis * axis.x * stretch, axis * axis.y * stretch, axis * axis.z * stretch))
            let shape = turn * (simd_float3x3(diagonal: SIMD3(repeating: size)) + along)
            let shift = joints[parent] - shape * rest[parent]
            moves[bone] = simd_float4x4(
                SIMD4(shape.columns.0, 0), SIMD4(shape.columns.1, 0), SIMD4(shape.columns.2, 0), SIMD4(shift, 1)
            )
        }
        for (index, vertex) in vertices.enumerated() {
            let place = SIMD4(vertex.position, 1)
            let normal = SIMD4(vertex.normal, 0)
            var point = SIMD4<Float>.zero
            var facing = SIMD4<Float>.zero
            for slot in 0..<3 where vertex.shares[slot] > 0.004 {
                let move = moves[Int(vertex.bones[slot])]
                point += move * place * vertex.shares[slot]
                facing += move * normal * vertex.shares[slot]
            }
            // As sobras desprezadas não podem puxar o ponto para a origem.
            positions[index] = SIMD3(point.x, point.y, point.z) / max(point.w, 0.5)
            normals[index] = simd_normalize(SIMD3(facing.x, facing.y, facing.z))
        }
    }

    /// Menor giro entre duas direções, também quando elas são opostas.
    private static func swing(from: SIMD3<Float>, to: SIMD3<Float>) -> simd_quatf {
        if simd_dot(from, to) < -0.9995 {
            let side = abs(from.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3(0, 1, 0)
            return simd_quatf(angle: .pi, axis: simd_normalize(simd_cross(from, side)))
        }
        return simd_quatf(from: from, to: to)
    }

    private static func frame(_ joints: [SIMD3<Float>]) -> simd_float3x3? {
        HandPose(joints: joints).map { simd_float3x3($0.orientation) }
    }
}

/// A mão em volta do controle, no espaço do modelo. Os dedos acompanham gatilho, grip, botões e analógico.
enum GripPose {
    /// Articulações da mão direita nos eixos do Blender: X para fora, Y para a frente, Z para o polegar.
    private static let joints: [SIMD3<Float>] = [
        SIMD3(0.030, -0.105, -0.064), SIMD3(0.034, -0.070, -0.033), SIMD3(0.040, -0.040, 0.000), SIMD3(0.030, -0.013, 0.021), SIMD3(0.0143, 0.010, 0.0255),
        SIMD3(0.0375, 0.000, -0.024), SIMD3(0.035, 0.041, -0.021), SIMD3(0.0165, 0.0545, -0.0245), SIMD3(-0.003, 0.0475, -0.0285),
        SIMD3(0.034, -0.0155, -0.0485), SIMD3(0.0055, 0.0055, -0.064), SIMD3(-0.021, -0.006, -0.0565), SIMD3(-0.027, -0.0270, -0.0405),
        SIMD3(0.0325, -0.0315, -0.0665), SIMD3(0.0045, -0.0110, -0.0815), SIMD3(-0.0205, -0.0215, -0.0745), SIMD3(-0.0260, -0.0410, -0.0595),
        SIMD3(0.0295, -0.0475, -0.0815), SIMD3(0.0060, -0.0290, -0.0935), SIMD3(-0.0150, -0.0355, -0.0895), SIMD3(-0.0215, -0.0510, -0.0775)
    ]

    /// Onde o polegar descansa: no analógico, ou no botão apertado.
    static func thumb(_ input: HandInput) -> SIMD3<Float> {
        if input.secondary { return SIMD3(-0.0075, 0.0105, 0.0150) }
        if input.primary { return SIMD3(0.0002, -0.0035, 0.0150) }
        if input.menu { return SIMD3(0.0160, -0.0085, 0.0140) }
        return SIMD3(0.0143 + input.stick.x * 0.0045, 0.0100 + input.stick.y * 0.0045, 0.0255)
    }

    /// `thumb` chega já suavizado, para o dedo viajar entre os botões.
    static func joints(_ hand: Hand, input: HandInput = HandInput(), thumb: SIMD3<Float>? = nil) -> [SIMD3<Float>] {
        var result = joints
        var tip = thumb ?? Self.thumb(input)
        // O analógico do lado esquerdo é o espelho do direito.
        if hand == .left, thumb == nil { tip.x -= 2 * input.stick.x * 0.0045 }
        result[4] = tip
        result[3] = (result[2] + tip) / 2 + SIMD3(0.003, 0.001, 0.0085)
        result[8] += SIMD3(0, -0.0068, 0.0005) * input.trigger
        result[7] += SIMD3(0, -0.0042, 0) * input.trigger
        for finger in [11, 12, 15, 16] { result[finger].x += 0.0024 * input.grip }
        return result.map { SIMD3($0.x * hand.side, $0.z, -$0.y) }
    }

    /// Palma de quem segura, para encaixar o controle na mão rastreada.
    static let palms: [Hand: HandPose] = Dictionary(uniqueKeysWithValues: Hand.allCases.compactMap { hand in
        HandPose(joints: joints(hand)).map { (hand, $0) }
    })
}
