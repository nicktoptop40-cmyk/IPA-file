import SwiftUI

/// Vidro translúcido com borda holográfica e sombra neon.
private struct GlassPanel: ViewModifier {
    @Environment(\.renderProfile) private var profile
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay {
                        shape.fill(
                            LinearGradient(
                                colors: [.white.opacity(0.75), .white.opacity(0.2)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                    }
                    .shadow(color: NeonTheme.violet.opacity(0.28 * profile.glow), radius: 18, y: 10)
            }
            .overlay {
                shape
                    .strokeBorder(NeonTheme.hologram, lineWidth: 1.2)
                    .opacity(0.35 + 0.65 * profile.glow)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func glassPanel(radius: CGFloat = NeonTheme.panelRadius) -> some View {
        modifier(GlassPanel(radius: radius))
    }
}
