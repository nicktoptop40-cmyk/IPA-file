import SwiftUI

/// Ponte do SwiftUI para a cena, com os gestos de olhar, tocar e deslizar.
struct VRSceneView: UIViewRepresentable {
    @Environment(\.renderProfile) private var profile
    let session: ExperienceSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeUIView(context: Context) -> VRMetalView {
        let view = VRMetalView(device: MTLCreateSystemDefaultDevice())
        view.session = session
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        pan.maximumNumberOfTouches = 1
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold))
        hold.minimumPressDuration = 0.25
        for gesture in [pan, tap, hold] as [UIGestureRecognizer] {
            view.addGestureRecognizer(gesture)
        }
        return view
    }

    func updateUIView(_ view: VRMetalView, context: Context) {
        view.preferredFramesPerSecond = profile.sceneFPS
        view.renderScale = profile.sceneScale
        view.samples = profile.sceneSamples
    }

    static func dismantleUIView(_ view: VRMetalView, coordinator: Coordinator) {
        view.isPaused = true
        view.session = nil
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
