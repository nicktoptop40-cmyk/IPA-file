import UIKit

/// Ajustes dentro do VR: seções à esquerda e opções à direita, tudo por pinça.
@MainActor
final class SettingsPanel: UIView {
    enum Page: String, CaseIterable {
        case general, hands, scenery, about

        var title: String {
            switch self {
            case .general: "Geral"
            case .hands: "Mãos"
            case .scenery: "Ambiente"
            case .about: "Sobre"
            }
        }

        var symbolName: String {
            switch self {
            case .general: "gearshape.fill"
            case .hands: "hand.raised.fill"
            case .scenery: "mountain.2.fill"
            case .about: "info.circle.fill"
            }
        }
    }

    static let size = CGSize(width: 720, height: 410)
    private static let sidebar: CGFloat = 196

    private let store: SettingsStore
    private let onCalibrate: () -> Void
    private(set) var page: Page
    private var tabs: [(page: Page, button: UIButton)] = []
    private let side = UIView()
    private var rows: [UIView] = []

    init(store: SettingsStore, page: Page = .general, onCalibrate: @escaping () -> Void) {
        self.store = store
        self.page = page
        self.onCalibrate = onCalibrate
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        side.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        addSubview(side)
        for item in Page.allCases {
            let button = PanelButton.make(title: item.title, symbol: item.symbolName, fontSize: 17) { [weak self] in self?.open(item) }
            button.contentHorizontalAlignment = .leading
            button.configuration?.contentInsets.leading = 14
            button.configuration?.imagePadding = 12
            tabs.append((item, button))
            addSubview(button)
        }
        open(page)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(store:page:onCalibrate:)")
    }

    func open(_ page: Page) {
        self.page = page
        for tab in tabs {
            tab.button.isSelected = tab.page == page
            tab.button.setNeedsUpdateConfiguration()
        }
        rows.forEach { $0.removeFromSuperview() }
        rows = switch page {
        case .general: generalRows()
        case .hands: handRows()
        case .scenery: [sceneryGrid()]
        case .about: aboutRows()
        }
        rows.forEach(addSubview)
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func refresh() { open(page) }

    // MARK: Páginas

    private func generalRows() -> [UIView] {
        [
            toggle("Sons", \.soundEnabled), toggle("Vibração", \.hapticsEnabled), toggle("Relógio de 24 horas", \.uses24HourClock),
            toggle("Abertura ao entrar no VR", \.showsIntro), toggle("Economia de energia", \.powerSaving)
        ]
    }

    private func handRows() -> [UIView] {
        let styles = HandStyle.allCases.map { style in
            option(style.label, isOn: store.settings.handStyle == style) { [weak self] in self?.store.settings.handStyle = style }
        }
        let calibrate = PanelButton.make(title: "Calibrar", symbol: "hand.pinch.fill", fontSize: 16) { [weak self] in self?.onCalibrate() }
        return [
            SettingsRow(title: "Aparência", controls: styles, width: 348),
            toggle("Reforço por cor", \.colorTracking, note: "Vale na próxima vez que você entrar"),
            stepper("Firmeza", \.handSmoothing, range: 0...1, step: 0.1),
            stepper("Tamanho da mão", \.handScale, range: 0.7...1.3, step: 0.05),
            SettingsRow(title: "Medir suas mãos de novo", controls: [calibrate], width: 140)
        ]
    }

    private func sceneryGrid() -> UIView {
        let kinds = EnvironmentKind.allCases.filter { $0 != .photo || EnvironmentPhoto.exists }
        return GridPanel(buttons: kinds.map { kind in
            SceneryButton(kind: kind, isOn: store.settings.environment == kind) { [weak self] in
                self?.store.settings.environment = kind
                self?.refresh()
            }
        }, columns: 3, spacing: 10)
    }

    private func aboutRows() -> [UIView] {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        return [
            SettingsRow(title: "VR BOX OS", note: "Versão \(version)", controls: [], width: 0),
            SettingsRow(title: "Mãos", note: "MediaPipe com reforço por cor", controls: [], width: 0),
            SettingsRow(title: "Câmera", note: "As imagens ficam só no iPhone", controls: [], width: 0)
        ]
    }

    // MARK: Controles

    private func toggle(_ title: String, _ key: WritableKeyPath<AppSettings, Bool>, note: String? = nil) -> UIView {
        let button = SwitchButton(isOn: store.settings[keyPath: key]) { [weak self] in self?.store.settings[keyPath: key] = $0 }
        button.accessibilityLabel = title
        return SettingsRow(title: title, note: note, controls: [button], width: 62)
    }

    private func option(_ title: String, isOn: Bool, action: @escaping () -> Void) -> UIButton {
        let button = PanelButton.make(title: title, fontSize: 14) { [weak self] in
            action()
            self?.refresh()
        }
        button.isSelected = isOn
        return button
    }

    private func stepper(_ title: String, _ key: WritableKeyPath<AppSettings, Double>, range: ClosedRange<Double>, step: Double) -> UIView {
        func move(_ symbol: String, _ way: Double) -> UIButton {
            PanelButton.make(symbol: symbol, fontSize: 16) { [weak self] in
                guard let self else { return }
                let value = ((self.store.settings[keyPath: key] + way * step) / step).rounded() * step
                self.store.settings[keyPath: key] = min(max(value, range.lowerBound), range.upperBound)
                self.refresh()
            }
        }
        let value = "\(Int((store.settings[keyPath: key] * 100).rounded())) %"
        return SettingsRow(title: title, note: value, controls: [move("minus", -1), move("plus", 1)], width: 124)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        side.frame = CGRect(x: 0, y: 0, width: Self.sidebar, height: bounds.height)
        for (index, tab) in tabs.enumerated() {
            tab.button.frame = CGRect(x: 12, y: 16 + CGFloat(index) * 56, width: Self.sidebar - 24, height: 48)
        }
        let area = CGRect(x: Self.sidebar + 14, y: 16, width: bounds.width - Self.sidebar - 28, height: bounds.height - 32)
        if page == .scenery {
            rows.first?.frame = area
            return
        }
        for (index, row) in rows.enumerated() {
            row.frame = CGRect(x: area.minX, y: area.minY + CGFloat(index) * 74, width: area.width, height: 66)
        }
    }
}

/// Uma linha: nome e nota à esquerda, controles à direita.
@MainActor
private final class SettingsRow: UIView {
    private let title = UILabel()
    private let note = UILabel()
    private let controls: [UIView]
    private let width: CGFloat

    init(title: String, note: String? = nil, controls: [UIView], width: CGFloat) {
        self.controls = controls
        self.width = width
        super.init(frame: .zero)
        backgroundColor = UIColor.white.withAlphaComponent(0.055)
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        self.title.text = title
        self.title.font = .systemFont(ofSize: 18, weight: .medium)
        self.title.textColor = PanelColor.text
        self.note.text = note
        self.note.font = .systemFont(ofSize: 14)
        self.note.textColor = PanelColor.soft
        self.note.isHidden = note == nil
        for label in [self.title, self.note] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
        }
        ([self.title, self.note] + controls).forEach(addSubview)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(title:note:controls:width:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let text = bounds.width - width - 44
        let hasNote = !note.isHidden
        title.frame = CGRect(x: 18, y: hasNote ? 10 : 0, width: text, height: hasNote ? 26 : bounds.height)
        note.frame = CGRect(x: 18, y: 36, width: text, height: 20)
        let gap: CGFloat = 6
        let each = (width - gap * CGFloat(controls.count - 1)) / CGFloat(max(controls.count, 1))
        for (index, control) in controls.enumerated() {
            let height: CGFloat = control is SwitchButton ? 34 : 46
            control.frame = CGRect(
                x: bounds.width - width - 14 + CGFloat(index) * (each + gap), y: (bounds.height - height) / 2, width: each, height: height
            )
        }
    }
}

/// Chave liga e desliga. É um botão, então a pinça e o olhar a acionam como qualquer outro.
@MainActor
final class SwitchButton: UIButton {
    private let knob = UIView()
    private(set) var isOn: Bool

    init(isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.isOn = isOn
        super.init(frame: .zero)
        knob.backgroundColor = .white
        knob.isUserInteractionEnabled = false
        addSubview(knob)
        addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.isOn.toggle()
            UIView.animate(withDuration: 0.18) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
            onChange(self.isOn)
        }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(isOn:onChange:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        backgroundColor = isOn ? PanelColor.accent : PanelColor.control
        let side = bounds.height - 6
        knob.layer.cornerRadius = side / 2
        knob.frame = CGRect(x: isOn ? bounds.width - side - 3 : 3, y: 3, width: side, height: side)
        accessibilityValue = isOn ? "Ligado" : "Desligado"
    }

    override var isHighlighted: Bool {
        didSet {
            layer.borderWidth = isHighlighted ? 2 : 0
            layer.borderColor = NeonUIColor.cyan.cgColor
        }
    }
}

/// Miniatura de um cenário.
@MainActor
private final class SceneryButton: UIButton {
    private let picture = UIImageView()
    private let caption = UILabel()
    private let isOn: Bool
    private static var pictures: [EnvironmentKind: UIImage] = [:]

    init(kind: EnvironmentKind, isOn: Bool, action: @escaping () -> Void) {
        self.isOn = isOn
        super.init(frame: .zero)
        addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        accessibilityLabel = kind.label
        picture.image = Self.picture(kind)
        picture.contentMode = picture.image?.isSymbolImage == true ? .center : .scaleAspectFill
        picture.tintColor = .white
        picture.backgroundColor = PanelColor.control
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 14
        picture.layer.cornerCurve = .continuous
        caption.text = kind.label
        caption.font = .systemFont(ofSize: 15, weight: .semibold)
        caption.textColor = .white
        caption.textAlignment = .center
        caption.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        picture.addSubview(caption)
        addSubview(picture)
        isHighlighted = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(kind:isOn:action:)")
    }

    /// O meio do panorama: o que se vê ao olhar para a frente.
    private static func picture(_ kind: EnvironmentKind) -> UIImage? {
        if let known = pictures[kind] { return known }
        if kind == .passthrough { return UIImage(systemName: "camera.viewfinder") }
        let panorama: UIImage? = ScenicEnvironment.small(kind, width: 1024) ?? Panorama.image(kind)
        guard let image = panorama?.cgImage else { return nil }
        let size = CGSize(width: Double(image.width), height: Double(image.height))
        let area = CGRect(x: size.width * 0.36, y: size.height * 0.3, width: size.width * 0.28, height: size.height * 0.34)
        let result = image.cropping(to: area).map { part in
            // Uma cópia pequena, para não segurar o panorama inteiro na memória.
            UIGraphicsImageRenderer(size: CGSize(width: 160, height: 97)).image { _ in
                UIImage(cgImage: part).draw(in: CGRect(x: 0, y: 0, width: 160, height: 97))
            }
        }
        pictures[kind] = result
        return result
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        caption.frame = CGRect(x: 0, y: bounds.height - 26, width: bounds.width, height: 26)
    }

    override var isHighlighted: Bool {
        didSet {
            picture.layer.borderWidth = isHighlighted || isOn ? 3 : 0
            picture.layer.borderColor = (isHighlighted ? NeonUIColor.cyan : PanelColor.accent).cgColor
        }
    }
}
