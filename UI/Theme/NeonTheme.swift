import SwiftUI

/// Identidade NEON WHITE: branco perolado, tinta escura, ciano e violeta holográficos.
enum NeonTheme {
    static let pearl = Color(red: 0.97, green: 0.98, blue: 1.00)
    static let mist = Color(red: 0.86, green: 0.91, blue: 0.98)
    static let ink = Color(red: 0.06, green: 0.08, blue: 0.17)
    static let inkSoft = Color(red: 0.29, green: 0.33, blue: 0.45)
    static let cyan = Color(red: 0.00, green: 0.82, blue: 1.00)
    /// Ciano escurecido para textos e ícones sobre branco.
    static let cyanDeep = Color(red: 0.00, green: 0.42, blue: 0.60)
    static let violet = Color(red: 0.54, green: 0.30, blue: 1.00)

    static let hologram = LinearGradient(
        colors: [cyan, violet], startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let panelRadius: CGFloat = 26
    /// Espaço reservado para a barra de sistema (topo) e para o dock (base).
    static let barClearance: CGFloat = 72
    static let dockClearance: CGFloat = 88

    static func display(_ style: Font.TextStyle) -> Font {
        .system(style, design: .default, weight: .heavy).width(.expanded)
    }
}
