import UIKit

/// Par de cores de um ícone.
struct TileTint: Equatable {
    var top: UIColor
    var bottom: UIColor

    init(_ top: Int, _ bottom: Int) {
        self.top = Self.color(top)
        self.bottom = Self.color(bottom)
    }

    private static func color(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static let fixed: [String: TileTint] = [
        "google": TileTint(0x5B9BFF, 0x2A62E0), "youtube": TileTint(0xFF5A52, 0xC4161C), "maps": TileTint(0x46D58A, 0x0E8F62),
        "wikipedia": TileTint(0x9AA4B5, 0x525C70), "twitch": TileTint(0xB07BFF, 0x6A2BD9), "instagram": TileTint(0xFF9A3D, 0xC12B8E),
        "telegram": TileTint(0x5CC8FF, 0x1C82D2), "roblox": TileTint(0x5A6478, 0x232A3A)
    ]
    private static let wheel = [
        TileTint(0x4FC3FF, 0x1668D8), TileTint(0xFF8A5C, 0xD83A4E), TileTint(0x7FE08A, 0x1D9A74), TileTint(0xC48BFF, 0x6C39DE),
        TileTint(0xFFD15C, 0xE8842A), TileTint(0xFF7EB6, 0xB932A0), TileTint(0x6BE3DA, 0x15849C)
    ]

    /// Cores próprias dos serviços conhecidos. Os outros ganham sempre a mesma, pelo nome.
    static func named(_ id: String) -> TileTint {
        fixed[id] ?? wheel[id.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 } % wheel.count]
    }
}

/// Ícone quadrado em degradê com o nome embaixo. Cresce e acende sob o raio.
@MainActor
final class TileButton: UIButton {
    private let plate = UIView()
    private let gradient = CAGradientLayer()
    private let symbol = UIImageView()
    private let caption = UILabel()
    private let side: CGFloat

    init(title: String, symbolName: String, tint: TileTint, side: CGFloat = 74, fontSize: CGFloat = 15, action: @escaping () -> Void) {
        self.side = side
        super.init(frame: .zero)
        addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        accessibilityLabel = title
        gradient.colors = [tint.top.cgColor, tint.bottom.cgColor]
        gradient.startPoint = CGPoint(x: 0.2, y: 0)
        gradient.endPoint = CGPoint(x: 0.8, y: 1)
        gradient.cornerRadius = side * 0.27
        gradient.cornerCurve = .continuous
        gradient.borderWidth = 1
        gradient.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        plate.layer.addSublayer(gradient)
        plate.layer.shadowColor = tint.top.cgColor
        plate.layer.shadowRadius = 12
        plate.layer.shadowOffset = .zero
        plate.layer.shadowOpacity = 0
        symbol.image = UIImage(systemName: symbolName)
            ?? UIImage(systemName: "app.fill")
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: side * 0.42, weight: .semibold)
        symbol.contentMode = .center
        symbol.tintColor = .white
        caption.text = title
        caption.font = .systemFont(ofSize: fontSize, weight: .medium)
        caption.textColor = PanelColor.text
        caption.textAlignment = .center
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.75
        plate.addSubview(symbol)
        for view in [plate, caption] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(title:symbolName:tint:action:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let text = caption.font.lineHeight + 2
        let top = max((bounds.height - side - text - 6) / 2, 0)
        plate.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        plate.center = CGPoint(x: bounds.midX, y: top + side / 2)
        gradient.frame = plate.bounds
        symbol.frame = plate.bounds
        caption.frame = CGRect(x: 2, y: top + side + 6, width: bounds.width - 4, height: text)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.plate.transform = self.isHighlighted ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
                self.plate.layer.shadowOpacity = self.isHighlighted ? 0.95 : 0
                self.caption.textColor = self.isHighlighted ? .white : PanelColor.text
            }
        }
    }
}

/// Tons das janelas em VR. Escuras, elas cansam menos e deixam o cenário aparecer.
enum PanelColor {
    static let window = UIColor(red: 0.085, green: 0.092, blue: 0.11, alpha: 0.97)
    static let glass = UIColor(red: 0.07, green: 0.076, blue: 0.095, alpha: 0.86)
    static let bar = UIColor(red: 0.12, green: 0.128, blue: 0.15, alpha: 1)
    static let control = UIColor(red: 0.19, green: 0.2, blue: 0.235, alpha: 1)
    static let accent = UIColor(red: 0.13, green: 0.42, blue: 0.98, alpha: 1)
    static let text = UIColor(white: 0.93, alpha: 1)
    static let soft = UIColor(white: 0.68, alpha: 1)
}
