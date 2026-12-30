import CoreGraphics

/// Converte entre a posição salva (0...1) e o centro da barra em pontos.
/// Guardar a fração mantém a barra visível ao girar o aparelho.
enum FloatingBarLayout {
    static let margin: CGFloat = 8

    static func center(for position: BarPosition, container: CGSize, bar: CGSize) -> CGPoint {
        let offsetX = freeSpace(container.width, bar.width) * CGFloat(clamp(position.x))
        let offsetY = freeSpace(container.height, bar.height) * CGFloat(clamp(position.y))
        return CGPoint(
            x: margin + bar.width / 2 + offsetX,
            y: margin + bar.height / 2 + offsetY
        )
    }

    /// Em um eixo sem espaço livre, mantém o valor de `current`.
    static func position(
        for center: CGPoint, container: CGSize, bar: CGSize, current: BarPosition
    ) -> BarPosition {
        BarPosition(
            x: fraction(center.x, container.width, bar.width) ?? current.x,
            y: fraction(center.y, container.height, bar.height) ?? current.y
        )
    }

    private static func freeSpace(_ container: CGFloat, _ bar: CGFloat) -> CGFloat {
        max(container - bar - margin * 2, 0)
    }

    private static func fraction(_ center: CGFloat, _ container: CGFloat, _ bar: CGFloat) -> Double? {
        let space = freeSpace(container, bar)
        guard space >= 1 else { return nil }
        return clamp(Double((center - margin - bar / 2) / space))
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
