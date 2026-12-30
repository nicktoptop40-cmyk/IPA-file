import UIKit

enum KeyboardKey: Equatable {
    case text(String), delete, enter
}

/// Botão com ação direta, usado pelas janelas da cena.
@MainActor
enum PanelButton {
    static func make(
        title: String? = nil, symbol: String? = nil, fontSize: CGFloat = 17, isDark: Bool = false,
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
            button.configuration?.baseBackgroundColor = isActive ? NeonUIColor.cyan : (isDark ? NeonUIColor.ink : .white)
            button.configuration?.baseForegroundColor = isDark && !isActive ? .white : NeonUIColor.ink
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
        field.textColor = NeonUIColor.ink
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
        field.textColor = text.isEmpty ? NeonUIColor.inkSoft : NeonUIColor.ink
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

/// Barra de título de uma janela da web.
@MainActor
final class WindowBar: UIView {
    private let address: UIButton
    private let buttons: [UIButton]

    init(back: @escaping () -> Void, reload: @escaping () -> Void, edit: @escaping () -> Void, close: @escaping () -> Void) {
        address = PanelButton.make(title: "Abrindo...", symbol: "magnifyingglass", fontSize: 15, action: edit)
        buttons = [
            PanelButton.make(symbol: "chevron.left", fontSize: 15, action: back),
            PanelButton.make(symbol: "arrow.clockwise", fontSize: 15, action: reload),
            PanelButton.make(symbol: "xmark", fontSize: 15, isDark: true, action: close)
        ]
        super.init(frame: .zero)
        (buttons + [address]).forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(back:reload:edit:close:)")
    }

    func show(title: String) {
        address.configuration?.title = title
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = bounds.height - 10
        buttons[0].frame = CGRect(x: 10, y: 5, width: 48, height: height)
        buttons[1].frame = CGRect(x: 64, y: 5, width: 48, height: height)
        buttons[2].frame = CGRect(x: bounds.width - 58, y: 5, width: 48, height: height)
        // O espaço livre dos lados do endereço serve para arrastar a janela.
        address.frame = CGRect(x: 150, y: 5, width: bounds.width - 246, height: height)
    }
}
