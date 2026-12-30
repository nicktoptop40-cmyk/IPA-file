import SwiftUI

/// Barra de sistema que pode ser arrastada para qualquer ponto da tela.
/// Dois toques devolvem a barra à posição original.
struct FloatingSystemBar: View {
    @Environment(SettingsStore.self) private var store
    @State private var barSize = CGSize(width: 340, height: 52)
    @GestureState private var translation = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let current = FloatingBarLayout.position(
                for: draggedCenter(translation, in: container),
                container: container, bar: barSize, current: store.settings.barPosition
            )
            SystemBar()
                .frame(width: max(min(container.width - FloatingBarLayout.margin * 2, 560), 0))
                .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { barSize = $0 })
                .scaleEffect(translation == .zero ? 1 : 1.03)
                .gesture(dragGesture(in: container))
                .onTapGesture(count: 2, perform: recenter)
                .accessibilityAction(named: "Recentralizar barra", recenter)
                .position(FloatingBarLayout.center(for: current, container: container, bar: barSize))
        }
    }

    private func draggedCenter(_ offset: CGSize, in container: CGSize) -> CGPoint {
        let saved = FloatingBarLayout.center(
            for: store.settings.barPosition, container: container, bar: barSize
        )
        return CGPoint(x: saved.x + offset.width, y: saved.y + offset.height)
    }

    private func dragGesture(in container: CGSize) -> some Gesture {
        // Coordenadas globais: as locais se moveriam junto com a barra durante o arrasto.
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($translation) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                store.settings.barPosition = FloatingBarLayout.position(
                    for: draggedCenter(value.translation, in: container),
                    container: container, bar: barSize, current: store.settings.barPosition
                )
            }
    }

    private func recenter() {
        store.settings.barPosition = .standard
    }
}
