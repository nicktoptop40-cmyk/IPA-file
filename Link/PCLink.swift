import CoreVideo
import Network
import Observation
import simd

/// Imagem pronta para a tela, com a cabeça e a abertura usadas pelo PC.
struct LinkFrame: @unchecked Sendable {
    var image: CVPixelBuffer
    var orientation: simd_quatf
    var tangent: SIMD2<Float>
}

/// Liga o app ao driver do SteamVR no PC, pela rede local.
@MainActor
@Observable
final class PCLink {
    enum Status: Equatable {
        case off, connecting, wrongCode, waitingVideo, streaming

        var title: String {
            switch self {
            case .off: "Desconectado"
            case .connecting: "Procurando o PC"
            case .wrongCode: "Código errado"
            case .waitingVideo: "Conectado ao PC"
            case .streaming: "Recebendo a imagem do PC"
            }
        }

        var hint: String {
            switch self {
            case .off: "Informe o endereço e o código do PC"
            case .connecting: "Abra o SteamVR no PC e use o mesmo Wi-Fi"
            case .wrongCode: "Confira os 8 dígitos no modo Roblox"
            case .waitingVideo: "Esperando a imagem do SteamVR"
            case .streaming: ""
            }
        }
    }

    struct Computer: Identifiable, Hashable {
        var name: String
        var endpoint: NWEndpoint
        var id: String { name }
    }

    private(set) var status = Status.off
    private(set) var computers: [Computer] = []

    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var browser: NWBrowser?

    /// Quadro mais novo. Lido a cada desenho.
    var frame: LinkFrame? { connection?.frame }

    /// Procura PCs com o driver ligado na rede local.
    func search() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_vrboxos._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { result -> Computer? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return Computer(name: name, endpoint: result.endpoint)
            }
            MainActor.assumeIsolated { self?.computers = found.sorted { $0.name < $1.name } }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stopSearch() {
        browser?.cancel()
        browser = nil
    }

    /// `host` é um endereço IP, ou o nome de um PC encontrado na rede.
    func connect(host: String, code: String, tangent: SIMD2<Float>, eyeDistance: Float, place: Int?) {
        disconnect()
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, code.count == 8 else { return }
        // Um PC encontrado na busca tem nome sem pontos; o serviço resolve o endereço atual dele.
        let endpoint: NWEndpoint = host.contains(".")
            ? .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: LinkMessage.port)!)
            : .service(name: host, type: "_vrboxos._tcp", domain: "local.", interface: nil)
        status = .connecting
        let connection = LinkConnection(endpoint: endpoint, code: code, tangent: tangent, eyeDistance: eyeDistance, place: place)
        connection.onStatus = { [weak self, weak connection] value in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection, self.status != value else { return }
                self.status = value
            }
        }
        self.connection = connection
        connection.start()
    }

    func disconnect() {
        connection?.stop()
        connection = nil
        status = .off
    }

    func send(head: HeadPose, hands: [LinkHand]) {
        connection?.sendPose(LinkMessage.pose(head: head, hands: hands))
    }
}

/// Conexão em uma fila própria. Reconecta sozinha até `stop()`.
final class LinkConnection: @unchecked Sendable {
    private let queue = DispatchQueue(label: "vrboxos.link", qos: .userInteractive)
    private let lock = NSLock()
    private let endpoint: NWEndpoint
    private let code: String
    private let tangent: SIMD2<Float>
    private let eyeDistance: Float
    private let decoder = VideoDecoder()

    private var connection: NWConnection?
    private var place: Int?
    private var isStopped = false
    private var isAccepted = false
    private var pendingPoses = 0
    private var attempt = 0
    private var stored: LinkFrame?
    var onStatus: (@Sendable (PCLink.Status) -> Void)?

    var frame: LinkFrame? { lock.withLock { stored } }

    init(endpoint: NWEndpoint, code: String, tangent: SIMD2<Float>, eyeDistance: Float, place: Int?) {
        self.endpoint = endpoint
        self.code = code
        self.tangent = tangent
        self.eyeDistance = eyeDistance
        self.place = place
    }

    func start() {
        queue.async { self.open() }
    }

    func stop() {
        queue.async {
            self.isStopped = true
            self.connection?.cancel()
            self.connection = nil
            self.decoder.reset()
        }
    }

    func sendPose(_ packet: Data) {
        queue.async {
            // Com a rede cheia, vale só a pose mais nova: as outras são descartadas.
            guard self.isAccepted, self.pendingPoses < 3, let connection = self.connection else { return }
            self.pendingPoses += 1
            connection.send(content: packet, completion: .contentProcessed { _ in
                if self.connection === connection { self.pendingPoses -= 1 }
            })
        }
    }

    private func open() {
        guard !isStopped else { return }
        attempt += 1
        let current = attempt
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.connectionTimeout = 5
        let parameters = NWParameters(tls: nil, tcp: options)
        parameters.serviceClass = .interactiveVideo
        let connection = NWConnection(to: endpoint, using: parameters)
        self.connection = connection
        isAccepted = false
        pendingPoses = 0
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready: self.receive(connection)
            case .failed, .waiting: self.retry()
            default: break
            }
        }
        connection.start(queue: queue)
        // Se o PC não responder ao convite, tenta de novo.
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.attempt == current, !self.isAccepted else { return }
            self.retry()
        }
    }

    private func retry(after delay: Double = 1.5, status: PCLink.Status = .connecting) {
        guard !isStopped, let old = connection else { return }
        connection = nil
        old.cancel()
        isAccepted = false
        lock.withLock { stored = nil }
        decoder.reset()
        onStatus?(status)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.connection == nil else { return }
            self.open()
        }
    }

    private func receive(_ connection: NWConnection) {
        read(connection, count: LinkMessage.headerSize) { [weak self] header in
            guard let self else { return }
            let size = Int(header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
            let kind = LinkMessage.Kind(rawValue: header[header.startIndex + 4])
            guard size <= LinkMessage.maximumSize else { return self.retry() }
            guard size > 0 else {
                self.handle(kind, Data(), connection)
                return
            }
            self.read(connection, count: size) { [weak self] body in self?.handle(kind, body, connection) }
        }
    }

    private func read(_ connection: NWConnection, count: Int, then: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, _ in
            guard let self, self.connection === connection else { return }
            guard let data, data.count == count else { return self.retry() }
            then(data)
        }
    }

    private func handle(_ kind: LinkMessage.Kind?, _ body: Data, _ connection: NWConnection) {
        switch kind {
        case .challenge:
            let hello = LinkMessage.hello(code: code, challenge: body, tangent: tangent, eyeDistance: eyeDistance)
            connection.send(content: hello, completion: .idempotent)
        case .accepted:
            isAccepted = true
            onStatus?(.waitingVideo)
            if let place {
                // Só na primeira conexão: ao reconectar, o jogo já está aberto.
                self.place = nil
                connection.send(content: LinkMessage.launch(place: place), completion: .idempotent)
            }
        case .rejected:
            retry(after: 5, status: .wrongCode)
            return
        case .video:
            if let video = LinkVideo(body) { show(video, connection) }
        default: break
        }
        receive(connection)
    }

    private func show(_ video: LinkVideo, _ connection: NWConnection) {
        let isDecoding = decoder.decode(video.data) { [weak self] image in
            guard let self else { return }
            let isFirst = self.lock.withLock {
                let isFirst = self.stored == nil
                self.stored = LinkFrame(image: image, orientation: video.orientation, tangent: video.tangent)
                return isFirst
            }
            if isFirst { self.onStatus?(.streaming) }
        }
        if !isDecoding { connection.send(content: LinkMessage.packet(.keyframe), completion: .idempotent) }
    }
}
