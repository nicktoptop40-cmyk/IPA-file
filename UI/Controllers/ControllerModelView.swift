import Combine
import RealityKit
import SwiftUI

/// Mostra os dois modelos do Blender em RealityKit e move as peças conforme os comandos.
struct ControllerModelView: UIViewRepresentable {
    let hub: ControllerHub

    func makeCoordinator() -> Coordinator {
        Coordinator(hub: hub)
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.84, green: 0.89, blue: 1, alpha: 1))
        context.coordinator.build(in: view)
        view.addGestureRecognizer(
            UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        )
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {}

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        coordinator.stop()
        view.scene.anchors.removeAll()
    }

    @MainActor
    final class Coordinator: NSObject {
        private struct MovingPart {
            var hand: Hand
            var part: ControllerPart
            var entity: Entity
            var rest: Transform
        }

        private let hub: ControllerHub
        private let turntable = Entity()
        private var parts: [MovingPart] = []
        private var updates: (any Cancellable)?
        private var yaw: Float = 0
        private var pitch: Float = 0.75

        init(hub: ControllerHub) {
            self.hub = hub
        }

        func build(in view: ARView) {
            let anchor = AnchorEntity(world: .zero)
            for hand in Hand.allCases {
                guard let url = Bundle.main.url(forResource: hand.modelName, withExtension: "usdz"),
                      let model = try? Entity.load(contentsOf: url) else { continue }
                let holder = Entity()
                holder.addChild(model)
                holder.position = SIMD3(hand.side * 0.066, 0.012, 0)
                turntable.addChild(holder)
                for part in ControllerPart.allCases {
                    guard let entity = model.findEntity(named: part.nodeName(hand)) else { continue }
                    parts.append(MovingPart(hand: hand, part: part, entity: entity, rest: entity.transform))
                }
            }
            anchor.addChild(turntable)

            for (direction, intensity, color) in [
                (SIMD3<Float>(0.4, 0.8, 1), Float(2600), UIColor.white),
                (SIMD3<Float>(-1, 0.2, 0.3), Float(1800), UIColor(red: 0.3, green: 0.8, blue: 1, alpha: 1)),
                (SIMD3<Float>(1, 0.1, -0.4), Float(1800), UIColor(red: 0.6, green: 0.4, blue: 1, alpha: 1))
            ] {
                let light = DirectionalLight()
                light.light.intensity = intensity
                light.light.color = color
                light.look(at: .zero, from: direction, relativeTo: nil)
                anchor.addChild(light)
            }

            let camera = PerspectiveCamera()
            camera.camera.fieldOfViewInDegrees = 32
            camera.look(at: .zero, from: SIMD3(0, 0.02, 0.52), relativeTo: nil)
            anchor.addChild(camera)
            view.scene.addAnchor(anchor)

            applyTurn()
            updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
                MainActor.assumeIsolated { self?.follow() }
            }
        }

        func stop() {
            updates?.cancel()
            updates = nil
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            let move = gesture.translation(in: gesture.view)
            gesture.setTranslation(.zero, in: gesture.view)
            yaw += Float(move.x) * 0.01
            pitch = min(max(pitch + Float(move.y) * 0.01, -1.4), 1.4)
            applyTurn()
        }

        private func applyTurn() {
            turntable.orientation = simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
                * simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        }

        private func follow() {
            let input = hub.read()
            for moving in parts {
                let hand = moving.hand == .left ? input.left : input.right
                let offset = moving.part.offset(hand, hand: moving.hand)
                moving.entity.position = moving.rest.translation + offset.translation
                moving.entity.orientation = moving.rest.rotation * offset.rotation
            }
        }
    }
}
