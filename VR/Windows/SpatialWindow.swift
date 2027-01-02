import UIKit
import WebKit

/// Janela flutuante: moldura escura com um conteúdo UIKit, a barra embaixo dele e a alça para arrastar.
@MainActor
final class SpatialWindow {
    enum Kind: Equatable {
        case launcher, dock, keyboard, settings, web(String)
    }

    static let barHeight: CGFloat = 46
    static let handleHeight: CGFloat = 26

    let kind: Kind
    let size: CGSize
    let view: UIView
    let content: UIView
    var placement: WindowPlacement
    /// Janelas de sistema não podem ser fechadas.
    let isMovable: Bool
    /// Fixa no espaço. Solta, a janela acompanha o usuário quando ele se vira ou anda.
    var isPinned: Bool
    /// Direção em relação à cabeça, nas janelas soltas.
    var followYaw: Float
    var isCatchingUp = false
    /// Ordem da última vez que foi pega: desempata janelas empilhadas.
    var raised = 0
    private let handle = UIView()
    private let body = UIView()
    private let isGlass: Bool

    /// Menor fica na frente. Faixas de 20 cm decidem primeiro; dentro delas, vale a última tocada.
    var depthOrder: Float { (placement.distance * 5).rounded() / 5 - 0.0005 * Float(raised) }

    var web: WebWindow? { content as? WebWindow }

    init(kind: Kind, content: UIView, contentSize: CGSize, placement: WindowPlacement, bar: UIView? = nil, isMovable: Bool = true,
         isPinned: Bool = true, isGlass: Bool = false) {
        self.kind = kind
        self.content = content
        self.placement = placement
        self.isMovable = isMovable
        self.isPinned = isPinned
        self.isGlass = isGlass
        followYaw = placement.yaw
        let strip = bar == nil ? 0 : Self.barHeight
        let bottom = isMovable ? Self.handleHeight : 0
        size = CGSize(width: contentSize.width, height: contentSize.height + strip + bottom)
        view = UIView(frame: CGRect(origin: .zero, size: size))

        body.frame = CGRect(x: 0, y: 0, width: size.width, height: contentSize.height + strip)
        body.backgroundColor = isGlass
            ? PanelColor.glass : PanelColor.window
        body.layer.cornerRadius = kind == .dock ? 34 : 26
        body.layer.cornerCurve = .continuous
        body.clipsToBounds = true
        view.addSubview(body)
        if let bar {
            bar.frame = CGRect(x: 0, y: contentSize.height, width: size.width, height: strip)
            bar.backgroundColor = PanelColor.bar
            body.addSubview(bar)
        }
        content.frame = CGRect(x: 0, y: 0, width: size.width, height: contentSize.height)
        body.addSubview(content)

        if isMovable {
            handle.frame = CGRect(x: size.width / 2 - 70, y: size.height - 15, width: 140, height: 8)
            handle.backgroundColor = UIColor.white.withAlphaComponent(0.85)
            handle.layer.cornerRadius = 4
            view.addSubview(handle)
        }
        setHandleActive(false)
    }

    func setHandleActive(_ isActive: Bool) {
        handle.backgroundColor = isActive ? NeonUIColor.cyan : UIColor.white.withAlphaComponent(0.85)
        // A moldura acende enquanto a janela está na mão.
        body.layer.borderWidth = isActive ? 4 : 1.5
        let rest = UIColor.white.withAlphaComponent(isGlass ? 0.16 : 0.2)
        body.layer.borderColor = (isActive ? NeonUIColor.cyan : rest).cgColor
    }

    func contains(_ point: CGPoint) -> Bool {
        CGRect(origin: .zero, size: size).contains(point)
    }

    func button(at point: CGPoint) -> UIButton? {
        var candidate = view.hitTest(point, with: nil)
        while let current = candidate {
            if let button = current as? UIButton { return button.isEnabled ? button : nil }
            candidate = current.superview
        }
        return nil
    }

    /// Ponto dentro do conteúdo, se ele estiver ali.
    func contentPoint(_ point: CGPoint) -> CGPoint? {
        let local = CGPoint(x: point.x - content.frame.minX, y: point.y - content.frame.minY)
        return content.bounds.contains(local) ? local : nil
    }
}

enum NeonUIColor {
    static let ink = UIColor(red: 0.06, green: 0.08, blue: 0.17, alpha: 1)
    static let inkSoft = UIColor(red: 0.29, green: 0.33, blue: 0.45, alpha: 1)
    static let cyan = UIColor(red: 0, green: 0.82, blue: 1, alpha: 1)
    static let violet = UIColor(red: 0.54, green: 0.3, blue: 1, alpha: 1)
}

/// Página da web em uma janela. É o site do serviço, não o app instalado no iPhone.
@MainActor
final class WebWindow: UIView, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    /// Título, endereço ou progresso mudou.
    var onChange: (() -> Void)?
    /// O toque caiu em um campo de texto.
    var onTextField: (() -> Void)?
    private var observations: [NSKeyValueObservation] = []

    init(url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = true
        addSubview(webView)
        observations = [
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.onChange?() } },
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.onChange?() } }
        ]
        webView.load(URLRequest(url: url))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(url:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        webView.frame = bounds
    }

    var title: String {
        let name = webView.title ?? ""
        return name.isEmpty ? (webView.url?.host() ?? "Abrindo...") : name
    }

    func click(at point: CGPoint) {
        webView.evaluateJavaScript(WebScripts.click(x: point.x, y: point.y)) { [weak self] result, _ in
            if result as? String == "texto" { self?.onTextField?() }
        }
    }

    func scroll(by delta: CGPoint, at point: CGPoint) {
        webView.evaluateJavaScript(WebScripts.scroll(x: point.x, y: point.y, deltaX: delta.x, deltaY: delta.y))
    }

    func type(_ key: KeyboardKey) {
        webView.evaluateJavaScript(WebScripts.type(key))
    }

    func close() {
        observations = []
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    /// Links de "nova aba" abrem na própria janela.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        webView.load(navigationAction.request)
        return nil
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob", "data"].contains(scheme) {
            decisionHandler(.allow)
            return
        }
        // Só o Roblox pode sair do app: o jogo nativo não roda dentro de uma página.
        if scheme == "roblox" || scheme == "robloxmobile", let url = navigationAction.request.url {
            UIApplication.shared.open(url)
        }
        decisionHandler(.cancel)
    }
}

/// Comandos enviados à página. Os valores numéricos e textos são sempre codificados.
enum WebScripts {
    static func click(x: CGFloat, y: CGFloat) -> String {
        """
        (function(x, y) {
          var el = document.elementFromPoint(x, y);
          if (!el) { return ''; }
          var o = {bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, button: 0};
          ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function(name) {
            var type = name.indexOf('pointer') === 0 && window.PointerEvent ? PointerEvent : MouseEvent;
            el.dispatchEvent(new type(name, o));
          });
          var field = el.closest('input, textarea, [contenteditable=""], [contenteditable="true"]');
          if (field) { field.focus(); }
          el.click ? el.click() : el.dispatchEvent(new MouseEvent('click', o));
          var a = document.activeElement;
          var kinds = ['button', 'submit', 'checkbox', 'radio', 'range', 'file', 'image', 'reset', 'color'];
          var isText = a && (a.isContentEditable || a.tagName === 'TEXTAREA' ||
            (a.tagName === 'INPUT' && kinds.indexOf(a.type) < 0));
          return isText ? 'texto' : '';
        })(\(Double(x)), \(Double(y)))
        """
    }

    /// Rola o primeiro bloco rolável sob o ponteiro, ou a página inteira.
    static func scroll(x: CGFloat, y: CGFloat, deltaX: CGFloat, deltaY: CGFloat) -> String {
        """
        (function(x, y, dx, dy) {
          var el = document.elementFromPoint(x, y);
          while (el && el !== document.body && el !== document.documentElement) {
            var s = getComputedStyle(el).overflowY;
            if ((s === 'auto' || s === 'scroll') && el.scrollHeight > el.clientHeight + 1) { el.scrollBy(dx, dy); return; }
            el = el.parentElement;
          }
          window.scrollBy(dx, dy);
        })(\(Double(x)), \(Double(y)), \(Double(deltaX)), \(Double(deltaY)))
        """
    }

    static func type(_ key: KeyboardKey) -> String {
        switch key {
        case .text(let value):
            return "document.execCommand('insertText', false, \(quoted(value)))"
        case .delete:
            return "document.execCommand('delete')"
        case .enter:
            return """
            (function() {
              var a = document.activeElement;
              if (!a) { return; }
              var o = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true};
              var proceed = a.dispatchEvent(new KeyboardEvent('keydown', o));
              a.dispatchEvent(new KeyboardEvent('keyup', o));
              if (proceed && a.form && a.tagName !== 'TEXTAREA') {
                a.form.requestSubmit ? a.form.requestSubmit() : a.form.submit();
              }
            })()
            """
        }
    }

    /// Texto como literal JavaScript, pelo codificador JSON.
    static func quoted(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}
