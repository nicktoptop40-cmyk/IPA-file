import SceneKit
import WebKit

/// O que a página recebe a cada quadro. Os nomes são os de `state` em webxr.js.
struct WebGameFeed: Encodable, Equatable {
    struct Place: Encodable, Equatable {
        var position: [Float]
        var orientation: [Float]
    }

    struct HandState: Encodable, Equatable {
        var position: [Float]
        var orientation: [Float]
        var stick: [Float]
        /// Ordem "xr-standard": gatilho, grip, touchpad, clique do analógico, A/X, B/Y.
        var buttons: [Float]
    }

    struct Lens: Encodable, Equatable {
        var center: [Float]
        var k1: Float
        var k2: Float
        var scale: Float
    }

    var head: Place
    var hands: [HandState?]
    var fov: Double
    /// Metade da distância entre as lentes, em metros.
    var eye: Double
    var lens: [Lens]

    /// Altura dos olhos sobre o chão do jogo. Baixa de propósito: é um jogo de gorila, e as mãos precisam alcançar o chão.
    static let eyeHeight: Float = 1.1
    /// A câmera só vê as mãos perto do rosto, então o braço do jogo estica mais que o real. Igual ao Apple Gorilla Z.
    static let reach: Float = GorillaExperience.armReach
    /// Do eixo dos dedos para o do cabo de um controle, que é como o WebXR descreve a mão.
    static let grip = simd_quatf(angle: .pi / 3, axis: SIMD3(1, 0, 0))

    init(frame: FrameContext, lens settings: LensSettings, size: CGSize, hasPad: Bool) {
        let floor = SIMD3<Float>(0, Self.eyeHeight, 0)
        let eyes = frame.pose.position
        head = Place(position: (eyes + floor).list, orientation: frame.pose.orientation.vector.list)
        hands = Hand.allCases.map { hand in
            let input = hand == .left ? frame.input.left : frame.input.right
            let pose: HandPose
            if let tracked = frame.hands[hand] {
                pose = HandPose(
                    position: eyes + (tracked.pose.position - eyes) * Self.reach, orientation: tracked.pose.orientation * Self.grip
                )
            } else if hasPad {
                pose = .resting(hand, head: frame.pose)
            } else {
                return nil
            }
            return HandState(
                position: (pose.position + floor).list, orientation: pose.orientation.vector.list,
                stick: [input.stick.x, input.stick.y],
                // O pulo do Cilla fica no clique do analógico esquerdo, que o app não lê: o X faz as vezes dele.
                buttons: [
                    input.trigger, input.grip, 0, hand == .left && input.primary ? 1 : 0,
                    input.primary ? 1 : 0, input.secondary ? 1 : 0
                ]
            )
        }
        fov = settings.fieldOfView
        eye = settings.separation / 2000
        let aspect = Double(size.width / 2 / max(size.height, 1))
        lens = Eye.allCases.map { eye in
            let value = LensGeometry.uniforms(
                for: eye, settings: settings, screenWidth: Double(max(size.width, size.height)), aspect: aspect
            )
            return Lens(center: [value.center.x, value.center.y], k1: value.k1, k2: value.k2, scale: value.scale)
        }
    }
}

private extension SIMD3<Float> {
    var list: [Float] { [x, y, z] }
}

private extension SIMD4<Float> {
    var list: [Float] { [x, y, z, w] }
}

/// Um jogo web em tela cheia. No headset ele roda em VR de verdade: `webxr.js` dá à página a API WebXR,
/// alimentada pela cabeça, pelas mãos e pelos controles do app. Na tela inteira valem os toques do próprio jogo.
@MainActor
final class WebGameExperience: NSObject, Experience {
    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    private(set) var nextKind: ExperienceKind?
    /// Nil quando os arquivos do jogo não estão no app.
    let webView: WKWebView?
    private(set) var isPresenting = false
    private(set) var isStereo: Bool?

    private let context: ExperienceContext
    private let title: String
    private let panel = TextPanel(width: 1.7, height: 0.42, fontSize: 60)
    private let encoder = JSONEncoder()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private var isFeeding = false
    private var pageStatus = ""

    init(context: ExperienceContext, title: String, folder: URL?) {
        self.context = context
        self.title = title
        webView = folder.map { folder in
            let configuration = WKWebViewConfiguration()
            configuration.setURLSchemeHandler(WebGameFiles(folder: folder), forURLScheme: WebGameFiles.scheme)
            configuration.allowsInlineMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = []
            let view = WKWebView(frame: UIScreen.main.bounds, configuration: configuration)
            view.isOpaque = true
            view.backgroundColor = .black
            view.scrollView.backgroundColor = .black
            view.scrollView.isScrollEnabled = false
            view.scrollView.contentInsetAdjustmentBehavior = .never
            return view
        }
        super.init()
        webView?.navigationDelegate = self
        webView?.uiDelegate = self
        webView?.configuration.userContentController.add(WeakMessageHandler(self), name: "vrbox")
        _ = EnvironmentStage.dress(scene, context.store.settings.environment)
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        panel.node.simdPosition = SIMD3(0, 1.7, -2.4)
        scene.rootNode.addChildNode(panel.node)
    }

    /// No headset a página só aparece quando já desenha em VR: o menu plano dela ficaria ilegível.
    var coversScene: Bool { webView != nil && (isPresenting || isStereo == false) }

    func update(_ frame: FrameContext) {
        guard let webView else {
            panel.show("\(title) não está neste app\nInclua com Scripts/adicionar_cilla.py")
            return
        }
        if isStereo != frame.isStereo { load(isStereo: frame.isStereo) }
        panel.show("Abrindo \(title)\n\(pageStatus.isEmpty ? "Para sair, mostre as duas mãos abertas" : pageStatus)")
        guard frame.isStereo else { return }
        // Uma mão aberta faz parte do jogo. As duas, erguidas e paradas, voltam para a Central.
        if let left = frame.hands.left, let right = frame.hands.right, min(left.menuProgress, right.menuProgress) > 0.7 {
            nextKind = .home
        }
        // Um quadro por vez: se a página atrasar, ela recebe o mais novo e não uma fila.
        guard !isFeeding else { return }
        let feed = WebGameFeed(
            frame: frame, lens: context.store.settings.lens, size: webView.bounds.size,
            hasPad: !context.services.controllers.names.isEmpty
        )
        guard let data = try? encoder.encode(feed) else { return }
        isFeeding = true
        webView.evaluateJavaScript("window.vrbox&&vrbox.feed(\(String(decoding: data, as: UTF8.self)));0") { [weak self] _, _ in
            self?.isFeeding = false
        }
    }

    private func load(isStereo: Bool) {
        guard let webView, let layer = Self.layer else { return }
        self.isStereo = isStereo
        isPresenting = false
        let scale = switch context.store.settings.quality {
        case .economy: 1.3
        case .balanced: 1.8
        case .ultra: 2.3
        }
        let scripts = webView.configuration.userContentController
        scripts.removeAllUserScripts()
        scripts.addUserScript(WKUserScript(
            source: "window.__vrboxConfig={stereo:\(isStereo),scale:\(scale),autoEnter:true};\n" + layer,
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        webView.isUserInteractionEnabled = !isStereo
        webView.load(URLRequest(url: URL(string: "\(WebGameFiles.scheme)://jogo/index.html")!))
    }

    private static let layer = Bundle.main.url(forResource: "webxr", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    fileprivate func receive(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "started": isPresenting = true
        case "ended": isPresenting = false
        case "status": pageStatus = (message["text"] as? String ?? "").capitalized
        case "haptic" where context.store.settings.hapticsEnabled:
            haptic.impactOccurred(intensity: min(max(message["strength"] as? Double ?? 0.5, 0.1), 1))
        default: break
        }
    }

    func stop() {
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.stopLoading()
        // Página vazia: sem isso o som e a partida seguiriam até o WebKit soltar a memória.
        webView?.loadHTMLString("", baseURL: nil)
        webView?.removeFromSuperview()
    }
}

extension WebGameExperience: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = action.request.url?.scheme ?? ""
        decisionHandler([WebGameFiles.scheme, "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }

    /// A memória do jogo acabou e o iOS fechou a página: abre de novo.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isFeeding = false
        if let isStereo { load(isStereo: isStereo) }
    }

    /// Só o microfone, para a voz entre jogadores. O iOS ainda pede a permissão do usuário.
    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }
}

/// O WebKit segura quem recebe as mensagens; este intermediário evita que a experiência nunca seja liberada.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WebGameExperience?

    init(_ target: WebGameExperience) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { target?.receive(body) }
    }
}
