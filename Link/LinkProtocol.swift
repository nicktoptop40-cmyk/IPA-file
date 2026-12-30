import CryptoKit
import Foundation
import simd

/// Mensagens trocadas com o driver do SteamVR. O mesmo está em SteamVR/src/protocol.h.
/// Cada uma tem o tamanho do conteúdo (UInt32), o tipo (UInt8) e o conteúdo, em little-endian.
enum LinkMessage {
    static let port: UInt16 = 9460
    static let headerSize = 5
    static let maximumSize = 8_000_000

    enum Kind: UInt8 {
        case challenge = 1, accepted, rejected, video
        case hello = 16, pose, keyframe, launch
    }

    static func packet(_ kind: Kind, _ body: Data = Data()) -> Data {
        var data = Data(capacity: headerSize + body.count)
        data.append(UInt32(body.count))
        data.append(kind.rawValue)
        data.append(body)
        return data
    }

    /// Prova que o app conhece o código sem enviá-lo pela rede.
    static func hello(code: String, challenge: Data, tangent: SIMD2<Float>, eyeDistance: Float) -> Data {
        let proof = HMAC<SHA256>.authenticationCode(for: challenge, using: SymmetricKey(data: Data(code.utf8)))
        var body = Data(proof)
        body.append(tangent.x)
        body.append(tangent.y)
        body.append(eyeDistance)
        return packet(.hello, body)
    }

    static func pose(head: HeadPose, hands: [LinkHand]) -> Data {
        var body = Data(capacity: 120)
        body.append(head.orientation)
        body.append(head.position)
        for hand in hands {
            body.append(UInt8(hand.pose == nil ? 0 : 1))
            body.append(hand.pose?.orientation ?? HeadMath.identity)
            body.append(hand.pose?.position ?? .zero)
            body.append(hand.input.stick.x)
            body.append(hand.input.stick.y)
            body.append(hand.input.trigger)
            body.append(hand.input.grip)
            body.append((hand.input.primary ? 1 : 0) | (hand.input.secondary ? 2 : 0) | (hand.input.menu ? 4 : 0) as UInt8)
        }
        return packet(.pose, body)
    }

    static func launch(place: Int) -> Data {
        var body = Data()
        body.append(UInt64(max(place, 0)))
        return packet(.launch, body)
    }
}

/// Uma mão como o SteamVR a recebe. Sem pose, ela está fora da câmera.
struct LinkHand {
    var pose: HandPose?
    var input = HandInput()
}

/// Um quadro H.264 e a cabeça com que o PC o desenhou.
struct LinkVideo {
    static let headerSize = 25

    var isKeyframe: Bool
    var tangent: SIMD2<Float>
    var orientation: simd_quatf
    var data: Data

    init?(_ body: Data) {
        guard body.count > Self.headerSize else { return nil }
        let bytes = Data(body)
        func number(_ index: Int) -> Float {
            Float(bitPattern: bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 1 + index * 4, as: UInt32.self)) })
        }
        isKeyframe = bytes[0] != 0
        tangent = SIMD2(number(0), number(1))
        let vector = SIMD4(number(2), number(3), number(4), number(5))
        guard tangent.x > 0.1, tangent.y > 0.1, tangent.x < 10, tangent.y < 10, simd_length(vector) > 0.5 else { return nil }
        orientation = simd_quatf(vector: simd_normalize(vector))
        data = bytes.subdata(in: Self.headerSize..<bytes.count)
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(_ value: Float) {
        append(value.bitPattern)
    }

    mutating func append(_ value: SIMD3<Float>) {
        for index in 0..<3 { append(value[index]) }
    }

    mutating func append(_ value: simd_quatf) {
        for index in 0..<4 { append(value.vector[index]) }
    }
}
