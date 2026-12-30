import UIKit

/// Desenha cada janela em perspectiva sobre a cena, uma vez por olho.
///
/// O conteúdo UIKit existe uma só vez. O Core Animation repete a camada para o olho direito,
/// então vídeos e páginas aparecem ao vivo nos dois lados.
/// Os cantos seguem a correção da lente. As bordas da janela continuam retas.
final class StereoWindowsView: UIView {
    private final class Slot: UIView {
        override class var layerClass: AnyClass { CAReplicatorLayer.self }
        let clip = UIView()

        init() {
            super.init(frame: .zero)
            clip.clipsToBounds = true
            addSubview(clip)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("Use init()")
        }
    }

    private var slots: [ObjectIdentifier: Slot] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Os gestos chegam pela cena, que calcula o raio de cada ponteiro.
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    func update(windows: [SpatialWindow], eyes: [EyeView]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let alive = Set(windows.map(ObjectIdentifier.init))
        for (id, slot) in slots where !alive.contains(id) {
            slot.removeFromSuperview()
            slots[id] = nil
        }
        for window in windows {
            let id = ObjectIdentifier(window)
            let slot = slots[id] ?? Slot()
            if slots[id] == nil {
                slots[id] = slot
                addSubview(slot)
            }
            if window.view.superview !== slot.clip {
                slot.clip.addSubview(window.view)
                window.view.layer.anchorPoint = .zero
                window.view.layer.position = .zero
            }
            place(window, in: slot, eyes: eyes)
        }
    }

    func clear() {
        update(windows: [], eyes: [])
    }

    private func place(_ window: SpatialWindow, in slot: Slot, eyes: [EyeView]) {
        let maps = eyes.compactMap { Self.map(window, eye: $0) }
        guard maps.count == eyes.count, let first = maps.first, let eye = eyes.first else {
            slot.isHidden = true
            return
        }
        slot.isHidden = false
        slot.clip.frame = eye.viewport
        // TEMPORÁRIO: compara nitidez no olho direito.
        let mode = UserDefaults.standard.integer(forKey: "nitidez")
        let fits = zip(maps, eyes).allSatisfy { map, eye in
            [CGPoint.zero, CGPoint(x: window.size.width, y: 0), CGPoint(x: 0, y: window.size.height),
             CGPoint(x: window.size.width, y: window.size.height)].allSatisfy { eye.viewport.contains(map.apply($0)) }
        }
        slot.clip.clipsToBounds = !(mode & 1 != 0 && fits)
        window.view.layer.shouldRasterize = mode & 2 != 0
        window.view.layer.rasterizationScale = 2
        window.view.layer.minificationFilter = .trilinear
        slot.layer.zPosition = -CGFloat(window.placement.distance)
        window.view.layer.transform = first.transform
        guard let replicator = slot.layer as? CAReplicatorLayer else { return }
        replicator.instanceCount = maps.count
        // O slot tem tamanho zero, então a transformação da cópia parte da origem da tela.
        replicator.instanceTransform = maps.count > 1 ? first.transition(to: maps[1]).transform : CATransform3DIdentity
    }

    static func map(_ window: SpatialWindow, eye: EyeView) -> Homography? {
        let size = window.size
        let corners = [
            CGPoint.zero, CGPoint(x: size.width, y: 0),
            CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)
        ].compactMap { eye.project(window.placement.position(of: $0, size: size)) }
        guard corners.count == 4 else { return nil }
        return Homography(size: size, corners: corners)
    }
}
