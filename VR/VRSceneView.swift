import SwiftUI

/// Ponte do SwiftUI para a cena, com os gestos de olhar, tocar, segurar e deslizar.
struct VRSceneView: UIViewRepresentable {
    @Environment(\.renderProfile) private var profile
    let session: ExperienceSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeUIView(context: Context) -> VRContainerView {
        let view = VRContainerView(session: session)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold))
        hold.minimumPressDuration = 0.25
        for gesture in [pan, tap, hold] as [UIGestureRecognizer] {
            // O contêiner também acompanha o dedo, para arrastar as janelas.
            gesture.cancelsTouchesInView = false
            view.addGestureRecognizer(gesture)
        }
        return view
    }

    func updateUIView(_ view: VRContainerView, context: Context) {
        view.apply(profile)
    }

    static func dismantleUIView(_ view: VRContainerView, coordinator: Coordinator) {
        view.stop()
    }

    @MainActor
    final class Coordinator: NSObject {
        private let session: ExperienceSession
        private var hasSwiped = false

        init(session: ExperienceSession) {
            self.session = session
        }

        @objc func tap() { session.tap() }

        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            session.isHolding = gesture.state == .began || gesture.state == .changed
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            // Nos apps, arrastar move e rola as janelas.
            guard session.windows == nil else { return }
            let move = gesture.translation(in: gesture.view)
            if session.kind == .runner {
                if gesture.state == .began { hasSwiped = false }
                guard !hasSwiped else { return }
                if abs(move.x) > 30, abs(move.x) > abs(move.y) {
                    hasSwiped = true
                    session.swipe(move.x > 0 ? 1 : -1)
                } else if move.y < -30 {
                    hasSwiped = true
                    session.tap()
                }
            } else {
                gesture.setTranslation(.zero, in: gesture.view)
                // Arrastar a cena para um lado gira o olhar para o outro.
                session.context.services.tracker.look(
                    deltaYaw: Float(move.x) * 0.005, deltaPitch: Float(move.y) * 0.005
                )
            }
        }
    }
}

/// Três camadas: a cena, as janelas de apps e os controles por cima delas.
final class VRContainerView: UIView {
    private let session: ExperienceSession
    private let sceneView: VRMetalView
    private let windowsView = StereoWindowsView(frame: .zero)
    private let handsView: VRMetalView
    private var webGame: UIView?

    init(session: ExperienceSession) {
        self.session = session
        let device = MTLCreateSystemDefaultDevice()
        sceneView = VRMetalView(device: device)
        handsView = VRMetalView(device: device, role: .hands)
        super.init(frame: .zero)
        backgroundColor = .black
        sceneView.session = session
        handsView.session = session
        handsView.isHidden = true
        handsView.isPaused = true
        for view in [sceneView, windowsView, handsView] as [UIView] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        sceneView.onStep = { [weak self] in
            self?.syncWindows()
            self?.syncWebGame()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(session:)")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for view in subviews { view.frame = bounds }
    }

    func apply(_ profile: RenderProfile) {
        for view in [sceneView, handsView] {
            view.preferredFramesPerSecond = profile.sceneFPS
            view.renderScale = profile.sceneScale
            view.samples = profile.sceneSamples
        }
    }

    func stop() {
        for view in [sceneView, handsView] {
            view.isPaused = true
            view.session = nil
        }
        sceneView.onStep = nil
        windowsView.clear()
        webGame?.removeFromSuperview()
    }

    private func syncWindows() {
        let windows = session.windows
        let isActive = windows != nil
        if handsView.isHidden == isActive {
            handsView.isHidden = !isActive
            handsView.isPaused = !isActive
            sceneView.presentsWithTransaction = isActive
        }
        guard let windows, bounds.width > 0, bounds.height > 0 else {
            windowsView.clear()
            return
        }
        windowsView.update(windows: windows.windows, eyes: eyes())
    }

    /// Enquanto abre, a página fica atrás da cena. Escondida de vez, o iOS a pausaria.
    private func syncWebGame() {
        let game = session.experience as? WebGameExperience
        if webGame !== game?.webView {
            webGame?.removeFromSuperview()
            webGame = game?.webView
            if let webGame {
                webGame.frame = bounds
                insertSubview(webGame, at: 0)
            }
        }
        guard let webGame, let game else { return }
        if game.coversScene, subviews.last !== webGame {
            bringSubviewToFront(webGame)
        } else if !game.coversScene, subviews.first !== webGame {
            sendSubviewToBack(webGame)
        }
    }

    private func eyes() -> [EyeView] {
        let rig = session.experience.rig
        guard session.isStereo else {
            return [EyeView(
                viewport: bounds, worldToCamera: rig.bodyToCamera(rig.centerCamera),
                fieldOfView: ExperienceSession.monoFieldOfView
            )]
        }
        let lens = session.context.store.settings.lens
        let half = CGSize(width: bounds.width / 2, height: bounds.height)
        return [(Eye.left, rig.leftCamera), (Eye.right, rig.rightCamera)].map { eye, camera in
            EyeView(
                viewport: CGRect(origin: CGPoint(x: eye == .left ? 0 : half.width, y: 0), size: half),
                worldToCamera: rig.bodyToCamera(camera), fieldOfView: lens.fieldOfView,
                lens: LensGeometry.uniforms(
                    for: eye, settings: lens, screenWidth: Double(max(bounds.width, bounds.height)),
                    aspect: Double(half.width / half.height)
                )
            )
        }
    }

    // MARK: Dedo na tela

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches, isDown: true) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches, isDown: true) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches, isDown: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches, isDown: false) }

    private func track(_ touches: Set<UITouch>, isDown: Bool) {
        guard let point = touches.first?.location(in: self), bounds.width > 0, bounds.height > 0 else { return }
        session.touchPoint = SIMD2(Float(point.x / bounds.width), Float(point.y / bounds.height))
        session.isTouching = isDown
    }
}
