import QuartzCore
import simd
import UIKit

/// Endereço digitado pelo usuário: site direto ou busca.
enum WebAddress {
    static func resolve(_ text: String) -> URL? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.lowercased().hasPrefix("http://") || value.lowercased().hasPrefix("https://") { return URL(string: value) }
        if value.contains("."), !value.contains(" "), !value.hasSuffix("."), let url = URL(string: "https://" + value) { return url }
        var search = URLComponents(string: "https://www.google.com/search")
        search?.queryItems = [URLQueryItem(name: "q", value: value)]
        return search?.url
    }
}

/// Janelas flutuantes: abre, posiciona e traduz pinça, olhar e toque em clique, rolagem e arraste.
@MainActor
final class WindowSystem {
    private enum PressMode {
        case button(UIButton)
        case drag(start: WindowPlacement, yaw: Float, pitch: Float)
        case content
        case nothing
    }

    private struct Press {
        var window: SpatialWindow
        var start: CGPoint
        var last: CGPoint
        var isScrolling = false
        var mode: PressMode
    }

    private enum TypingTarget {
        case address(SpatialWindow), page(SpatialWindow)
    }

    static let maximumWebWindows = 3
    static let webSize = CGSize(width: 660, height: 400)
    private static let slots: [Float] = [0, 0.98, -0.98]

    private(set) var windows: [SpatialWindow] = []
    /// Um botão ou uma página foi acionado neste quadro.
    private(set) var didActivate = false
    var onRecenter: () -> Void = {}
    var onExit: () -> Void = {}

    private let shortcuts: [AppShortcut]
    private var presses: [Pointer.Source: Press] = [:]
    private var wasDown: [Pointer.Source: Bool] = [:]
    private var cursors: [Pointer.Source: UIView] = [:]
    private var hovered: [Pointer.Source: UIButton] = [:]
    private var dwellTime: Float = 0
    private var isDwellSpent = false
    private var resize: (window: SpatialWindow, separation: Float, width: Float)?
    private var typingTarget: TypingTarget?
    private var typed = ""
    private weak var keyboard: KeyboardPanel?

    init(shortcuts: [AppShortcut], initialURL: URL?) {
        self.shortcuts = shortcuts.filter { $0.webURL != nil }
        openDock()
        if let initialURL { open(initialURL) } else { toggleLauncher() }
    }

    var webWindows: [SpatialWindow] { windows.filter { $0.web != nil } }

    // MARK: Janelas

    @discardableResult
    func open(_ url: URL) -> SpatialWindow {
        if webWindows.count >= Self.maximumWebWindows, let oldest = webWindows.first { close(oldest) }
        let taken = webWindows.map(\.placement.yaw)
        let yaw = Self.slots.first { slot in !taken.contains { abs($0 - slot) < 0.5 } } ?? 0
        let content = WebWindow(url: url)
        // Os botões são criados antes da janela existir, então a referência entra depois.
        weak var reference: SpatialWindow?
        let bar = WindowBar(
            back: { [weak content] in content?.webView.goBack() },
            reload: { [weak content] in content?.webView.reload() },
            edit: { [weak self] in if let window = reference { self?.type(into: .address(window)) } },
            close: { [weak self] in if let window = reference { self?.close(window) } }
        )
        let window = SpatialWindow(
            kind: .web(url.absoluteString), content: content, contentSize: Self.webSize,
            placement: WindowPlacement(yaw: yaw, pitch: 0.05, distance: 1.7, width: 1.55), bar: bar
        )
        reference = window
        content.onChange = { [weak bar, weak content] in bar?.show(title: content?.title ?? "") }
        content.onTextField = { [weak self, weak window] in if let window { self?.type(into: .page(window)) } }
        windows.append(window)
        if let launcher = windows.first(where: { $0.kind == .launcher }) { close(launcher) }
        return window
    }

    func close(_ window: SpatialWindow) {
        window.web?.close()
        window.view.removeFromSuperview()
        windows.removeAll { $0 === window }
        presses = presses.filter { $0.value.window !== window }
        if resize?.window === window { resize = nil }
        switch typingTarget {
        case .address(let target) where target === window, .page(let target) where target === window: closeKeyboard()
        default: break
        }
    }

    func closeAll() {
        windows.forEach(close)
    }

    func toggleLauncher() {
        if let launcher = windows.first(where: { $0.kind == .launcher }) {
            close(launcher)
            return
        }
        let buttons = shortcuts.prefix(12).map { shortcut in
            PanelButton.make(title: shortcut.name, symbol: shortcut.symbolName, fontSize: 17, placement: .top) { [weak self] in
                if let url = shortcut.webURL { self?.open(url) }
            }
        }
        windows.append(SpatialWindow(
            kind: .launcher, content: GridPanel(buttons: Array(buttons), columns: 4),
            contentSize: CGSize(width: 600, height: CGFloat((buttons.count + 3) / 4) * 116 + 12),
            placement: WindowPlacement(yaw: 0, pitch: 0.06, distance: 1.45, width: 1.2)
        ))
    }

    private func openDock() {
        let buttons = [
            PanelButton.make(title: "Apps", symbol: "square.grid.2x2", isDark: true) { [weak self] in self?.toggleLauncher() },
            PanelButton.make(title: "Teclado", symbol: "keyboard") { [weak self] in self?.toggleKeyboard() },
            PanelButton.make(title: "Centralizar", symbol: "scope") { [weak self] in self?.onRecenter() },
            PanelButton.make(title: "Sair", symbol: "xmark") { [weak self] in self?.onExit() }
        ]
        windows.append(SpatialWindow(
            kind: .dock, content: GridPanel(buttons: buttons, columns: 4, spacing: 8), contentSize: CGSize(width: 600, height: 66),
            placement: WindowPlacement(yaw: 0, pitch: -0.68, distance: 1.2, width: 0.85), isMovable: false
        ))
    }

    // MARK: Teclado

    private func toggleKeyboard() {
        if keyboard != nil {
            closeKeyboard()
        } else if let window = webWindows.last {
            type(into: .page(window))
        }
    }

    private func type(into target: TypingTarget) {
        typingTarget = target
        typed = ""
        if keyboard == nil {
            let panel = KeyboardPanel { [weak self] in self?.receive($0) }
            keyboard = panel
            let yaw: Float = switch target {
            case .address(let window), .page(let window): window.placement.yaw
            }
            windows.append(SpatialWindow(
                kind: .keyboard, content: panel, contentSize: KeyboardPanel.size,
                placement: WindowPlacement(yaw: yaw, pitch: -0.40, distance: 1.15, width: 0.95)
            ))
        }
        showTyped()
    }

    private func closeKeyboard() {
        typingTarget = nil
        keyboard = nil
        if let window = windows.first(where: { $0.kind == .keyboard }) { close(window) }
    }

    private func showTyped() {
        let placeholder: String = switch typingTarget {
        case .address: "Pesquise ou digite um site"
        default: "Digite no campo da página"
        }
        keyboard?.show(text: typed, placeholder: placeholder)
    }

    func receive(_ key: KeyboardKey) {
        switch key {
        case .text(let value): typed += value
        case .delete: typed = String(typed.dropLast())
        case .enter: break
        }
        switch typingTarget {
        case .page(let window):
            window.web?.type(key)
            if key == .enter { closeKeyboard() }
        case .address(let window):
            if key == .enter {
                if let url = WebAddress.resolve(typed) { window.web?.webView.load(URLRequest(url: url)) }
                closeKeyboard()
            }
        case nil: break
        }
        showTyped()
    }

    // MARK: Ponteiros

    /// Janela mais próxima sob o raio.
    func hit(_ pointer: Pointer) -> (window: SpatialWindow, point: CGPoint, distance: Float)? {
        var best: (window: SpatialWindow, point: CGPoint, distance: Float)?
        for window in windows {
            guard let hit = window.placement.hit(origin: pointer.origin, direction: pointer.direction, size: window.size),
                  window.contains(hit.point), hit.distance < best?.distance ?? .infinity else { continue }
            best = (window, hit.point, hit.distance)
        }
        return best
    }

    /// `scroll` vem do analógico. `dwell` é o tempo para acionar um botão só com o olhar.
    func update(pointers: [Pointer], scroll: Float, elapsed: Float, dwell: Float) {
        didActivate = false
        let sources = Set(pointers.map(\.source))
        for source in Array(wasDown.keys) where !sources.contains(source) { release(source, isCancelled: source != .touch) }

        for pointer in pointers {
            let target = presses[pointer.source] == nil ? hit(pointer) : nil
            let before = wasDown[pointer.source] ?? false
            wasDown[pointer.source] = pointer.isDown
            if pointer.isDown, !before, let target {
                begin(pointer, target)
            } else if pointer.isDown {
                move(pointer)
            } else if before {
                release(pointer.source, isCancelled: false)
            }
            show(pointer, target: target)
            if let target, abs(scroll) > 0.2, let point = target.window.contentPoint(target.point) {
                target.window.web?.scroll(by: CGPoint(x: 0, y: -Double(scroll * elapsed) * 1100), at: point)
            }
            if pointer.source == .gaze { hover(pointer, elapsed: elapsed, dwell: dwell) }
        }
        resizeWithBothHands(pointers)
    }

    private func begin(_ pointer: Pointer, _ target: (window: SpatialWindow, point: CGPoint, distance: Float)) {
        let mode: PressMode
        if let button = target.window.button(at: target.point) {
            mode = .button(button)
        } else if target.window.web != nil, target.window.contentPoint(target.point) != nil {
            mode = .content
        } else if target.window.isMovable {
            let angles = Self.angles(pointer, distance: target.distance)
            mode = .drag(start: target.window.placement, yaw: angles.yaw, pitch: angles.pitch)
            target.window.setHandleActive(true)
        } else {
            mode = .nothing
        }
        presses[pointer.source] = Press(window: target.window, start: target.point, last: target.point, mode: mode)
    }

    private func move(_ pointer: Pointer) {
        guard var press = presses[pointer.source] else { return }
        switch press.mode {
        case .drag(let start, let yaw, let pitch):
            guard resize == nil else { return }
            let angles = Self.angles(pointer, distance: start.distance)
            let turn = atan2(sin(angles.yaw - yaw), cos(angles.yaw - yaw))
            press.window.placement.yaw = start.yaw + turn
            press.window.placement.pitch = min(
                max(start.pitch + angles.pitch - pitch, -WindowPlacement.pitchLimit), WindowPlacement.pitchLimit
            )
        case .content:
            guard let hit = press.window.placement.hit(
                origin: pointer.origin, direction: pointer.direction, size: press.window.size
            ) else { return }
            if hypot(hit.point.x - press.start.x, hit.point.y - press.start.y) > 22 { press.isScrolling = true }
            if press.isScrolling, let anchor = press.window.contentPoint(press.start) {
                press.window.web?.scroll(
                    by: CGPoint(x: press.last.x - hit.point.x, y: press.last.y - hit.point.y), at: anchor
                )
            }
            press.last = hit.point
        case .button, .nothing:
            break
        }
        presses[pointer.source] = press
    }

    private func release(_ source: Pointer.Source, isCancelled: Bool) {
        wasDown[source] = nil
        guard let press = presses.removeValue(forKey: source) else {
            clearCursor(source)
            return
        }
        press.window.setHandleActive(false)
        if !isCancelled {
            switch press.mode {
            case .button(let button):
                button.sendActions(for: .primaryActionTriggered)
                didActivate = true
            case .content where !press.isScrolling:
                // Vale o ponto do início: a mão sempre se mexe um pouco ao soltar a pinça.
                if let point = press.window.contentPoint(press.start) { press.window.web?.click(at: point) }
                didActivate = true
            default: break
            }
        }
        clearCursor(source)
    }

    /// Duas pinças na moldura da mesma janela mudam o tamanho dela.
    private func resizeWithBothHands(_ pointers: [Pointer]) {
        let dragging = pointers.filter { pointer in
            if case .drag? = presses[pointer.source]?.mode { return true }
            return false
        }
        guard dragging.count == 2, let window = presses[dragging[0].source]?.window,
              presses[dragging[1].source]?.window === window else {
            // Ao soltar uma das mãos, a outra continua a partir de onde a janela está.
            if let window = resize?.window {
                resize = nil
                for pointer in dragging {
                    let angles = Self.angles(pointer, distance: window.placement.distance)
                    presses[pointer.source]?.mode = .drag(start: window.placement, yaw: angles.yaw, pitch: angles.pitch)
                }
            }
            return
        }
        let separation = max(simd_distance(dragging[0].origin, dragging[1].origin), 0.05)
        if let resize {
            let width = resize.width * separation / resize.separation
            window.placement.width = min(max(width, WindowPlacement.widthRange.lowerBound), WindowPlacement.widthRange.upperBound)
        } else {
            resize = (window, separation, window.placement.width)
        }
    }

    private func hover(_ pointer: Pointer, elapsed: Float, dwell: Float) {
        let button = hovered[.gaze]
        guard let button, !pointer.isDown else {
            dwellTime = 0
            isDwellSpent = false
            return
        }
        guard !isDwellSpent else { return }
        dwellTime += elapsed
        if dwellTime >= dwell {
            isDwellSpent = true
            dwellTime = 0
            button.sendActions(for: .primaryActionTriggered)
            didActivate = true
        }
    }

    private func show(_ pointer: Pointer, target: (window: SpatialWindow, point: CGPoint, distance: Float)?) {
        let press = presses[pointer.source]
        guard let window = press?.window ?? target?.window,
              let point = press.map(\.last) ?? target?.point else {
            clearCursor(pointer.source)
            return
        }
        let button = target.flatMap { $0.window.button(at: $0.point) }
        if hovered[pointer.source] !== button, press == nil {
            hovered[pointer.source]?.isHighlighted = false
            button?.isHighlighted = true
            hovered[pointer.source] = button
            dwellTime = 0
            isDwellSpent = false
        }
        let cursor = cursors[pointer.source] ?? makeCursor(pointer.source)
        if cursor.superview !== window.view { window.view.addSubview(cursor) }
        cursor.isHidden = false
        cursor.center = point
        cursor.transform = CGAffineTransform(scaleX: pointer.isDown ? 0.6 : 1, y: pointer.isDown ? 0.6 : 1)
    }

    private func clearCursor(_ source: Pointer.Source) {
        hovered[source]?.isHighlighted = false
        hovered[source] = nil
        cursors[source]?.isHidden = true
    }

    private func makeCursor(_ source: Pointer.Source) -> UIView {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        view.isUserInteractionEnabled = false
        view.layer.cornerRadius = 10
        view.layer.borderWidth = 3
        view.layer.borderColor = UIColor.white.cgColor
        view.backgroundColor = source == .hand(.right) ? NeonUIColor.violet : NeonUIColor.cyan
        cursors[source] = view
        return view
    }

    /// Direção, vista dos olhos, do ponto que está a `distance` no raio.
    private static func angles(_ pointer: Pointer, distance: Float) -> (yaw: Float, pitch: Float) {
        let point = pointer.origin + pointer.direction * distance
        return (atan2(-point.x, -point.z), asin(min(max(point.y / max(simd_length(point), 0.001), -1), 1)))
    }
}
