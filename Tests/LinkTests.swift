import CoreVideo
import CryptoKit
import Network
import simd
import XCTest
@testable import VRBoxOS

final class LinkTests: XCTestCase {
    /// Tamanhos fixos em SteamVR/src/protocol.h.
    func testMessagesMatchDriverLayout() {
        let pose = LinkMessage.pose(head: HeadPose(), hands: [LinkHand(), LinkHand()])
        XCTAssertEqual(pose.count, 5 + 120)
        XCTAssertEqual([UInt8](pose.prefix(5)), [120, 0, 0, 0, 17])
        let hello = LinkMessage.hello(code: "12345678", challenge: Data(count: 16), tangent: SIMD2(1, 1), eyeDistance: 0.064)
        XCTAssertEqual(hello.count, 5 + 44)
        XCTAssertEqual([UInt8](LinkMessage.launch(place: 258)), [8, 0, 0, 0, 19, 2, 1, 0, 0, 0, 0, 0, 0])
    }

    func testPoseCarriesHandAndButtons() {
        var input = HandInput(trigger: 1)
        input.secondary = true
        let hand = HandPose(position: SIMD3(0.25, 0, 0), orientation: HeadMath.identity)
        let body = [UInt8](LinkMessage.pose(head: HeadPose(), hands: [LinkHand(pose: hand, input: input), LinkHand()]).dropFirst(5))
        XCTAssertEqual(body[28], 1, "mão visível")
        // 0,25 em ponto flutuante, depois da orientação da mão.
        XCTAssertEqual(Array(body[45..<49]), [0, 0, 0x80, 0x3E])
        XCTAssertEqual(body[73], 2, "botão Y")
        XCTAssertEqual(body[74], 0, "a outra mão está fora da câmera")
    }

    func testVideoHeaderRejectsBadData() {
        XCTAssertNil(LinkVideo(Data(count: 10)))
        XCTAssertNil(LinkVideo(Data(count: 60)), "abertura zero")
    }

    func testAnnexBSplitting() {
        let stream = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 0, 0, 3, 1, 9])
        XCTAssertEqual(VideoDecoder.units(in: stream).map { [UInt8]($0) }, [[0x67, 1, 2], [0x68, 3], [0x65, 0, 0, 3, 1, 9]])
    }

    func testFistWalksWhereTheHandMoves() {
        var stick = FistStick()
        func hand(_ position: SIMD3<Float>, isFist: Bool = true) -> TrackedHand {
            TrackedHand(pose: HandPose(position: position), isFist: isFist)
        }
        XCTAssertEqual(stick.update(hand: hand(.zero), headYaw: 0), .zero)
        XCTAssertEqual(stick.update(hand: hand(SIMD3(0.01, 0, 0)), headYaw: 0), .zero, "tremor não anda")
        XCTAssertEqual(stick.update(hand: hand(SIMD3(0, 0, -0.2)), headYaw: 0).y, 1, accuracy: 0.001)
        // Virado 90 graus para a esquerda, mover a mão para a esquerda do corpo é ir em frente.
        XCTAssertEqual(stick.update(hand: hand(SIMD3(-0.2, 0, 0)), headYaw: .pi / 2).y, 1, accuracy: 0.001)
        XCTAssertEqual(stick.update(hand: hand(SIMD3(0, 0, -0.2), isFist: false), headYaw: 0), .zero)
    }

    /// Um PC de mentira envia o vídeo gravado do driver real. Passa por pareamento, rede e decodificação.
    @MainActor
    func testReceivesDriverVideoOverNetwork() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "driver", withExtension: "h264"))
        let pc = try FakePC(video: Data(contentsOf: url), code: "12345678")
        defer { pc.stop() }
        try await pc.start()

        let link = PCLink()
        link.connect(host: "127.0.0.1", code: "12345678", tangent: SIMD2(0.76, 0.7), eyeDistance: 0.064, place: 920_587_237)
        for _ in 0..<100 where link.frame == nil { try await Task.sleep(for: .milliseconds(100)) }
        let frame = try XCTUnwrap(link.frame, "estado: \(link.status)")
        XCTAssertEqual(frame.tangent, SIMD2(0.85, 0.8))
        XCTAssertEqual(CVPixelBufferGetWidth(frame.image), 1280)
        XCTAssertEqual(CVPixelBufferGetHeight(frame.image), 640)
        // O padrão do teste: faixa branca em cima, vermelho no olho esquerdo, azul no direito.
        XCTAssertGreaterThan(luma(frame.image, 300, 30), 220)
        XCTAssertEqual(luma(frame.image, 300, 300), 52, accuracy: 12)
        XCTAssertEqual(luma(frame.image, 940, 300), 29, accuracy: 12)

        link.send(head: HeadPose(), hands: [LinkHand(), LinkHand()])
        for _ in 0..<50 where pc.poses == 0 || pc.place == 0 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThan(pc.poses, 0)
        XCTAssertEqual(pc.place, 920_587_237)
        XCTAssertEqual(link.status, .streaming)
        link.disconnect()
        XCTAssertNil(link.frame)
    }

    @MainActor
    func testWrongCodeIsReported() async throws {
        let pc = try FakePC(video: Data(), code: "12345678")
        defer { pc.stop() }
        try await pc.start()
        let link = PCLink()
        link.connect(host: "127.0.0.1", code: "87654321", tangent: SIMD2(1, 1), eyeDistance: 0.064, place: nil)
        for _ in 0..<50 where link.status != .wrongCode { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(link.status, .wrongCode)
        link.disconnect()
    }

    private func luma(_ image: CVPixelBuffer, _ x: Int, _ y: Int) -> Double {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return -1 }
        let offset = y * CVPixelBufferGetBytesPerRowOfPlane(image, 0) + x
        return Double(base.load(fromByteOffset: offset, as: UInt8.self))
    }
}

/// O outro lado do protocolo, como o driver o implementa.
private final class FakePC: @unchecked Sendable {
    private let queue = DispatchQueue(label: "pc")
    private let listener: NWListener
    private let video: Data
    private let code: String
    private let challenge = Data((0..<16).map { UInt8($0) })
    private let lock = NSLock()
    private var counts = (poses: 0, place: 0)
    private var connections: [NWConnection] = []

    var poses: Int { lock.withLock { counts.poses } }
    var place: Int { lock.withLock { counts.place } }

    init(video: Data, code: String) throws {
        self.video = video
        self.code = code
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: LinkMessage.port)!)
    }

    func start() async throws {
        listener.newConnectionHandler = { [self] connection in
            connections.append(connection)
            connection.start(queue: queue)
            connection.send(content: LinkMessage.packet(.challenge, challenge), completion: .idempotent)
            read(connection)
        }
        listener.start(queue: queue)
        for _ in 0..<50 where listener.state != .ready { try await Task.sleep(for: .milliseconds(50)) }
    }

    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }

    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 5, maximumLength: 5) { [self] header, _, _, _ in
            guard let header, header.count == 5 else { return }
            let bytes = [UInt8](header)
            let size = Int(bytes[0]) | Int(bytes[1]) << 8
            guard size > 0 else { return read(connection) }
            connection.receive(minimumIncompleteLength: size, maximumLength: size) { [self] body, _, _, _ in
                guard let body else { return }
                handle(bytes[4], [UInt8](body), connection)
                read(connection)
            }
        }
    }

    private func handle(_ kind: UInt8, _ body: [UInt8], _ connection: NWConnection) {
        switch LinkMessage.Kind(rawValue: kind) {
        case .hello:
            let key = SymmetricKey(data: Data(code.utf8))
            guard Data(HMAC<SHA256>.authenticationCode(for: challenge, using: key)) == Data(body.prefix(32)) else {
                connection.send(content: LinkMessage.packet(.rejected), completion: .idempotent)
                return
            }
            connection.send(content: LinkMessage.packet(.accepted, Data(count: 16)), completion: .idempotent)
            var frame = Data([1])
            for value in [0.85, 0.8, 0, 0, 0, 1] as [Float] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { frame.append(contentsOf: $0) }
            }
            connection.send(content: LinkMessage.packet(.video, frame + video), completion: .idempotent)
        case .pose: lock.withLock { counts.poses += 1 }
        case .launch:
            lock.withLock { counts.place = body.enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) } }
        default: break
        }
    }
}
