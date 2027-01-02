import UIKit

enum KeyboardKey: Equatable {
    case text(String), delete, enter
}

/// Botão com ação direta, usado pelas janelas da cena.
@MainActor
enum PanelButton {
    static func make(
        title: String? = nil, symbol: String? = nil, fontSize: CGFloat = 17, isDark: Bool = false, isGlass: Bool = false,
        placement: NSDirectionalRectEdge = .leading, action: @escaping () -> Void
    ) -> UIButton {
        var style = UIButton.Configuration.filled()
        style.title = title
        style.image = symbol.flatMap { UIImage(systemName: $0) }
        style.imagePlacement = placement
        style.imagePadding = 6
        style.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: fontSize + 2, weight: .semibold)
        style.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            return result
        }
        style.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        style.titleLineBreakMode = .byTruncatingTail
        style.cornerStyle = .large
        let button = UIButton(configuration: style, primaryAction: UIAction { _ in action() })
        button.configurationUpdateHandler = { button in
            let isActive = button.isHighlighted
            let rest = isGlass ? UIColor.white.withAlphaComponent(0.13) : (isDark || button.isSelected ? PanelColor.accent : PanelColor.control)
            button.configuration?.baseBackgroundColor = isActive ? NeonUIColor.cyan : rest
            button.configuration?.baseForegroundColor = isActive ? NeonUIColor.ink : .white
            // Cresce e brilha sob o raio, para o alvo ficar claro antes da pinça.
            button.layer.shadowColor = NeonUIColor.cyan.cgColor
            button.layer.shadowRadius = 10
            button.layer.shadowOffset = .zero
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                button.transform = isActive ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
                button.layer.shadowOpacity = isActive ? 0.9 : 0
            }
        }
        return button
    }
}

/// Grade de botões de tamanho igual.
@MainActor
final class GridPanel: UIView {
    private let columns: Int
    private let spacing: CGFloat

    init(buttons: [UIButton], columns: Int, spacing: CGFloat = 12) {
        self.columns = columns
        self.spacing = spacing
        super.init(frame: .zero)
        buttons.forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(buttons:columns:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rows = max((subviews.count + columns - 1) / columns, 1)
        let width = (bounds.width - spacing * CGFloat(columns + 1)) / CGFloat(columns)
        let height = (bounds.height - spacing * CGFloat(rows + 1)) / CGFloat(rows)
        for (index, view) in subviews.enumerated() {
            view.frame = CGRect(
                x: spacing + CGFloat(index % columns) * (width + spacing),
                y: spacing + CGFloat(index / columns) * (height + spacing), width: width, height: height
            )
        }
    }
}

/// Launcher em páginas, trocadas com a passada da mão ou com as setas.
@MainActor
final class LauncherPanel: UIView {
    static let size = CGSize(width: 660, height: 330)
    static let perPage = 8
    private static let columns = 4

    private let pages: [[UIButton]]
    private(set) var page = 0
    private let dots = UILabel()
    private lazy var back = PanelButton.make(symbol: "chevron.left", fontSize: 15, isGlass: true) { [weak self] in self?.turn(by: -1) }
    private lazy var forward = PanelButton.make(symbol: "chevron.right", fontSize: 15, isGlass: true) { [weak self] in self?.turn(by: 1) }

    var pageCount: Int { pages.count }

    /// Cada seção começa em uma página nova.
    init(sections: [[UIButton]]) {
        pages = sections.flatMap { buttons in
            stride(from: 0, to: buttons.count, by: Self.perPage).map { Array(buttons[$0..<min($0 + Self.perPage, buttons.count)]) }
        }
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        dots.textAlignment = .center
        pages.first?.forEach(addSubview)
        [back, forward, dots].forEach(addSubview)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(sections:)")
    }

    /// Devolve falso na primeira ou na última página.
    @discardableResult
    func turn(by step: Int) -> Bool {
        let goal = page + step
        guard pages.indices.contains(goal) else { return false }
        pages[page].forEach { $0.removeFromSuperview() }
        page = goal
        for (index, button) in pages[page].enumerated() { insertSubview(button, at: index) }
        refresh()
        setNeedsLayout()
        layoutIfNeeded()
        // A página entra pelo lado para onde a mão puxou.
        for button in pages[page] {
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = CGFloat(step.signum()) * 160
            slide.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            for animation in [slide, fade] {
                animation.duration = 0.24
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                button.layer.add(animation, forKey: animation.keyPath)
            }
        }
        return true
    }

    private func refresh() {
        let text = NSMutableAttributedString()
        for index in pages.indices {
            text.append(NSAttributedString(string: " ● ", attributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: index == page ? NeonUIColor.cyan : UIColor.white.withAlphaComponent(0.35)
            ]))
        }
        dots.attributedText = text
        back.isEnabled = page > 0
        forward.isEnabled = page < pages.count - 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let gap: CGFloat = 12
        let footer: CGFloat = 40
        let width = (bounds.width - gap * CGFloat(Self.columns + 1)) / CGFloat(Self.columns)
        let height = (bounds.height - footer - gap * 3) / 2
        guard pages.indices.contains(page) else { return }
        for (index, button) in pages[page].enumerated() {
            button.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            button.center = CGPoint(
                x: gap + CGFloat(index % Self.columns) * (width + gap) + width / 2,
                y: gap + CGFloat(index / Self.columns) * (height + gap) + height / 2
            )
        }
        let y = bounds.height - footer
        back.frame = CGRect(x: gap, y: y, width: 70, height: 32)
        forward.frame = CGRect(x: bounds.width - gap - 70, y: y, width: 70, height: 32)
        dots.frame = CGRect(x: 90, y: y, width: bounds.width - 180, height: 32)
    }
}

/// Barra de sistema: hora, bateria e sinal das mãos à esquerda, ícones coloridos à direita.
@MainActor
final class DockPanel: UIView {
    static let size = CGSize(width: 800, height: 92)
    private let status = UILabel()
    private let divider = UIView()
    private let bars = (0..<3).map { _ in UIView() }
    private let grid: GridPanel

    init(buttons: [UIButton]) {
        grid = GridPanel(buttons: buttons, columns: buttons.count, spacing: 4)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        status.numberOfLines = 2
        divider.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        bars.forEach { $0.layer.cornerRadius = 2.5 }
        ([status, divider, grid] + bars).forEach(addSubview)
        show(time: "", battery: "", quality: .none)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(buttons:)")
    }

    /// Três barras, como o sinal do celular, na cor da qualidade do rastreamento.
    func show(time: String, battery: String, quality: TrackingQuality) {
        let text = NSMutableAttributedString(string: time, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 25, weight: .semibold), .foregroundColor: UIColor.white
        ])
        text.append(NSAttributedString(string: "\n" + battery, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium), .foregroundColor: PanelColor.soft
        ]))
        status.attributedText = text
        for (index, bar) in bars.enumerated() {
            bar.backgroundColor = index < quality.rawValue ? quality.color : UIColor.white.withAlphaComponent(0.22)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        status.frame = CGRect(x: 26, y: 8, width: 118, height: bounds.height - 16)
        divider.frame = CGRect(x: 184, y: 18, width: 1, height: bounds.height - 36)
        for (index, bar) in bars.enumerated() {
            let height = CGFloat(10 + index * 8)
            bar.frame = CGRect(x: 148 + CGFloat(index) * 9, y: bounds.midY + 13 - height, width: 6, height: height)
        }
        grid.frame = CGRect(x: 190, y: 0, width: bounds.width - 200, height: bounds.height)
    }
}

/// Teclado flutuante em português, com a linha do texto digitado.
@MainActor
final class KeyboardPanel: UIView {
    static let size = CGSize(width: 660, height: 310)
    private static let letters = ["1234567890", "qwertyuiop", "asdfghjklç", "zxcvbnm,.-"]

    private let field = UILabel()
    private var keys: [[(button: UIButton, weight: CGFloat)]] = []
    private var letterButtons: [(button: UIButton, letter: String)] = []
    private var isUppercase = false
    private let onKey: (KeyboardKey) -> Void

    init(onKey: @escaping (KeyboardKey) -> Void) {
        self.onKey = onKey
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        field.font = .systemFont(ofSize: 19, weight: .medium)
        field.textColor = PanelColor.text
        field.lineBreakMode = .byTruncatingHead
        addSubview(field)
        for row in Self.letters {
            keys.append(row.map { character in
                let letter = String(character)
                let button = PanelButton.make(title: letter, fontSize: 21) { [weak self] in self?.press(letter) }
                letterButtons.append((button, letter))
                return (button, 1)
            })
        }
        keys.append([
            (PanelButton.make(symbol: "shift", fontSize: 18) { [weak self] in self?.toggleCase() }, 1.4),
            (PanelButton.make(title: "@", fontSize: 19) { [weak self] in self?.onKey(.text("@")) }, 1),
            (PanelButton.make(title: "/", fontSize: 19) { [weak self] in self?.onKey(.text("/")) }, 1),
            (PanelButton.make(title: "espaço", fontSize: 17) { [weak self] in self?.onKey(.text(" ")) }, 3.6),
            (PanelButton.make(symbol: "delete.left", fontSize: 18) { [weak self] in self?.onKey(.delete) }, 1.4),
            (PanelButton.make(title: "Ir", fontSize: 19, isDark: true) { [weak self] in self?.onKey(.enter) }, 1.6)
        ])
        keys.flatMap { $0 }.forEach { addSubview($0.button) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(onKey:)")
    }

    func show(text: String, placeholder: String) {
        field.text = text.isEmpty ? placeholder : text
        field.textColor = text.isEmpty ? PanelColor.soft : PanelColor.text
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        field.frame = CGRect(x: 20, y: 8, width: bounds.width - 40, height: 30)
        let gap: CGFloat = 6
        let height = (bounds.height - 44 - gap * CGFloat(keys.count)) / CGFloat(keys.count)
        for (index, row) in keys.enumerated() {
            let total = row.reduce(0) { $0 + $1.weight }
            let unit = (bounds.width - gap * CGFloat(row.count + 1)) / total
            var x = gap
            for key in row {
                key.button.frame = CGRect(x: x, y: 44 + CGFloat(index) * (height + gap), width: unit * key.weight, height: height)
                x += unit * key.weight + gap
            }
        }
    }

    private func press(_ letter: String) {
        onKey(.text(isUppercase ? letter.uppercased() : letter))
        if isUppercase { toggleCase() }
    }

    private func toggleCase() {
        isUppercase.toggle()
        for item in letterButtons {
            item.button.configuration?.title = isUppercase ? item.letter.uppercased() : item.letter
        }
    }
}

/// Barra de uma janela da web, embaixo da página: fechar, endereço e botões.
@MainActor
final class WindowBar: UIView {
    private let address: UIButton
    private let buttons: [UIButton]

    init(
        back: @escaping () -> Void, reload: @escaping () -> Void, edit: @escaping () -> Void, pin: @escaping () -> Void,
        close: @escaping () -> Void
    ) {
        address = PanelButton.make(title: "Abrindo...", symbol: "magnifyingglass", fontSize: 15, action: edit)
        buttons = [
            PanelButton.make(symbol: "chevron.left", fontSize: 15, action: back),
            PanelButton.make(symbol: "arrow.clockwise", fontSize: 15, action: reload),
            PanelButton.make(symbol: "pin.fill", fontSize: 15, action: pin),
            PanelButton.make(symbol: "xmark", fontSize: 15, action: close)
        ]
        super.init(frame: .zero)
        (buttons + [address]).forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(back:reload:edit:pin:close:)")
    }

    func show(title: String) {
        address.configuration?.title = title
    }

    func show(isPinned: Bool) {
        buttons[2].configuration?.image = UIImage(systemName: isPinned ? "pin.fill" : "pin.slash")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.height - 10
        buttons[3].frame = CGRect(x: 10, y: 5, width: 48, height: height)
        buttons[0].frame = CGRect(x: 64, y: 5, width: 48, height: height)
        buttons[1].frame = CGRect(x: bounds.width - 112, y: 5, width: 48, height: height)
        buttons[2].frame = CGRect(x: bounds.width - 58, y: 5, width: 48, height: height)
        // O espaço livre dos lados do endereço serve para arrastar a janela.
        address.frame = CGRect(x: 150, y: 5, width: bounds.width - 300, height: height)
    }
}

/// Barra de uma janela do sistema: fechar e o nome dela. O resto serve para arrastar.
@MainActor
final class TitleBar: UIView {
    private let close: UIButton
    private let title = UILabel()

    init(title: String, close: @escaping () -> Void) {
        self.close = PanelButton.make(symbol: "xmark", fontSize: 15, action: close)
        super.init(frame: .zero)
        self.title.text = title
        self.title.font = .systemFont(ofSize: 17, weight: .semibold)
        self.title.textColor = PanelColor.text
        self.title.textAlignment = .center
        [self.close, self.title].forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(title:close:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        close.frame = CGRect(x: 10, y: 5, width: 48, height: bounds.height - 10)
        title.frame = CGRect(x: 70, y: 0, width: bounds.width - 140, height: bounds.height)
    }
}
