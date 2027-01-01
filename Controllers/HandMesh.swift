import SceneKit
import simd

/// Malha da mão refeita a cada quadro a partir das 21 articulações: um tubo por osso e uma esfera por junta.
/// Tudo sai em uma só geometria por mão, para custar poucos comandos de desenho.
struct HandMesh {
    struct Bone {
        var from: HandJoint
        var to: HandJoint
        var start: Float
        var end: Float
    }

    private(set) var positions: [SIMD3<Float>] = []
    private(set) var normals: [SIMD3<Float>] = []

    private static let sides = 10
    private static let rings = 6

    /// Ossos da silhueta, com a grossura de uma mão adulta média em metros.
    static let flesh: [Bone] = [
        Bone(from: .wrist, to: .thumbCMC, start: 0.016, end: 0.0145), Bone(from: .thumbCMC, to: .thumbMCP, start: 0.0145, end: 0.0112),
        Bone(from: .thumbMCP, to: .thumbIP, start: 0.0112, end: 0.0098), Bone(from: .thumbIP, to: .thumbTip, start: 0.0098, end: 0.0078),
        Bone(from: .indexMCP, to: .indexPIP, start: 0.0104, end: 0.0088), Bone(from: .indexPIP, to: .indexDIP, start: 0.0088, end: 0.0078),
        Bone(from: .indexDIP, to: .indexTip, start: 0.0078, end: 0.0066),
        Bone(from: .middleMCP, to: .middlePIP, start: 0.0106, end: 0.009), Bone(from: .middlePIP, to: .middleDIP, start: 0.009, end: 0.0079),
        Bone(from: .middleDIP, to: .middleTip, start: 0.0079, end: 0.0067),
        Bone(from: .ringMCP, to: .ringPIP, start: 0.01, end: 0.0085), Bone(from: .ringPIP, to: .ringDIP, start: 0.0085, end: 0.0075),
        Bone(from: .ringDIP, to: .ringTip, start: 0.0075, end: 0.0064),
        Bone(from: .littleMCP, to: .littlePIP, start: 0.009, end: 0.0074), Bone(from: .littlePIP, to: .littleDIP, start: 0.0074, end: 0.0066),
        Bone(from: .littleDIP, to: .littleTip, start: 0.0066, end: 0.0057),
        // Palma: os leques se sobrepõem e fecham os vãos entre os metacarpos.
        Bone(from: .wrist, to: .indexMCP, start: 0.0155, end: 0.0118), Bone(from: .wrist, to: .middleMCP, start: 0.0155, end: 0.012),
        Bone(from: .wrist, to: .ringMCP, start: 0.0155, end: 0.0115), Bone(from: .wrist, to: .littleMCP, start: 0.0155, end: 0.0105),
        Bone(from: .thumbCMC, to: .indexMCP, start: 0.0135, end: 0.0108), Bone(from: .thumbMCP, to: .indexMCP, start: 0.0085, end: 0.009),
        Bone(from: .indexMCP, to: .middleMCP, start: 0.0112, end: 0.0114), Bone(from: .middleMCP, to: .ringMCP, start: 0.0114, end: 0.0108),
        Bone(from: .ringMCP, to: .littleMCP, start: 0.0108, end: 0.0098)
    ]

    /// Esqueleto: linhas finas entre as articulações.
    static let skeleton: [Bone] = {
        let chains: [[HandJoint]] = [
            [.wrist, .thumbCMC, .thumbMCP, .thumbIP, .thumbTip], [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
            [.middleMCP, .middlePIP, .middleDIP, .middleTip], [.ringMCP, .ringPIP, .ringDIP, .ringTip],
            [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip], [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
        ]
        return chains.flatMap { chain in zip(chain, chain.dropFirst()).map { Bone(from: $0, to: $1, start: 0.0015, end: 0.0015) } }
    }()

    /// Triângulos, iguais em todos os quadros.
    static func indices(boneCount: Int) -> [UInt16] {
        var result: [UInt16] = []
        for bone in 0..<boneCount {
            let base = bone * sides * 2
            for side in 0..<sides {
                let next = (side + 1) % sides
                let (a, b, c, d) = (base + side, base + next, base + sides + side, base + sides + next)
                result += [a, b, c, b, d, c].map(UInt16.init)
            }
        }
        for joint in HandJoint.allCases.indices {
            let base = boneCount * sides * 2 + joint * sides * rings
            for ring in 0..<(rings - 1) {
                for side in 0..<sides {
                    let next = (side + 1) % sides
                    let (a, b) = (base + ring * sides + side, base + ring * sides + next)
                    result += [a, b, a + sides, b, b + sides, a + sides].map(UInt16.init)
                }
            }
        }
        return result
    }

    private static let circle: [SIMD2<Float>] = (0..<sides).map {
        let angle = Float($0) / Float(sides) * 2 * .pi
        return SIMD2(cos(angle), sin(angle))
    }

    private static let ball: [SIMD3<Float>] = (0..<rings).flatMap { ring -> [SIMD3<Float>] in
        let angle = Float(ring) / Float(rings - 1) * .pi
        return circle.map { SIMD3($0.x * sin(angle), cos(angle), $0.y * sin(angle)) }
    }

    /// `jointRadius` nil usa a maior grossura dos ossos que chegam em cada junta.
    mutating func rebuild(joints: [SIMD3<Float>], bones: [Bone], jointRadius: Float? = nil, scale: Float = 1) {
        positions.removeAll(keepingCapacity: true)
        normals.removeAll(keepingCapacity: true)
        var radii = [Float](repeating: jointRadius ?? 0, count: joints.count)
        for bone in bones {
            let (a, b) = (joints[bone.from], joints[bone.to])
            if jointRadius == nil {
                radii[bone.from.rawValue] = max(radii[bone.from.rawValue], bone.start)
                radii[bone.to.rawValue] = max(radii[bone.to.rawValue], bone.end)
            }
            let length = simd_distance(a, b)
            let axis = length > 0.0001 ? (b - a) / length : SIMD3(0, 1, 0)
            let helper: SIMD3<Float> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(helper, axis))
            let v = simd_cross(axis, u)
            for (center, radius) in [(a, bone.start), (b, bone.end)] {
                for point in Self.circle {
                    let normal = u * point.x + v * point.y
                    positions.append(center + normal * radius * scale)
                    normals.append(normal)
                }
            }
        }
        for (center, radius) in zip(joints, radii) {
            for normal in Self.ball {
                positions.append(center + normal * radius * scale)
                normals.append(normal)
            }
        }
    }
}
