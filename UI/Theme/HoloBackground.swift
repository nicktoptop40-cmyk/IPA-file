import SwiftUI

/// Cenário de fundo: céu perolado, piso em perspectiva e partículas.
struct HoloBackground: View {
    @Environment(\.renderProfile) private var profile
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let profile = profile
        let isPaused = !profile.isAnimated || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1 / profile.framesPerSecond, paused: isPaused)) { timeline in
            let time = profile.isAnimated ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                Self.drawSky(in: &context, size: size, glow: profile.glow)
                Self.drawFloor(in: &context, size: size, time: time, profile: profile)
                Self.drawParticles(in: &context, size: size, time: time, profile: profile)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func drawSky(in context: inout GraphicsContext, size: CGSize, glow: Double) {
        let area = Path(CGRect(origin: .zero, size: size))
        context.fill(area, with: .linearGradient(
            Gradient(colors: [NeonTheme.pearl, NeonTheme.mist]),
            startPoint: .zero,
            endPoint: CGPoint(x: 0, y: size.height)
        ))
        let reach = max(size.width, size.height) * 0.7
        let halos: [(Color, CGPoint)] = [
            (NeonTheme.cyan, CGPoint(x: size.width * 0.1, y: size.height * 0.45)),
            (NeonTheme.violet, CGPoint(x: size.width * 0.95, y: size.height * 0.6))
        ]
        for (color, center) in halos {
            context.fill(area, with: .radialGradient(
                Gradient(colors: [color.opacity(0.32 * glow), color.opacity(0)]),
                center: center, startRadius: 0, endRadius: reach
            ))
        }
    }

    private static func drawFloor(
        in context: inout GraphicsContext, size: CGSize, time: Double, profile: RenderProfile
    ) {
        let horizon = size.height * 0.62
        let depth = size.height - horizon
        let middle = size.width / 2
        var lines = Path()

        for index in -10...10 {
            let offset = CGFloat(index)
            lines.move(to: CGPoint(x: middle + offset * size.width * 0.05, y: horizon))
            lines.addLine(to: CGPoint(x: middle + offset * size.width * 0.32, y: size.height))
        }

        // O quadrado da fração aproxima as linhas do horizonte, como em perspectiva real.
        let phase = (time * 0.25).truncatingRemainder(dividingBy: 1)
        for row in 0..<profile.gridRows {
            let fraction = (Double(row) + phase) / Double(profile.gridRows)
            let y = horizon + depth * CGFloat(fraction * fraction)
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
        }

        let strength = 0.15 + 0.45 * profile.glow
        context.stroke(lines, with: .linearGradient(
            Gradient(colors: [NeonTheme.cyan.opacity(0), NeonTheme.violet.opacity(strength)]),
            startPoint: CGPoint(x: 0, y: horizon),
            endPoint: CGPoint(x: 0, y: size.height)
        ), lineWidth: 1)
    }

    private static func drawParticles(
        in context: inout GraphicsContext, size: CGSize, time: Double, profile: RenderProfile
    ) {
        for index in 0..<profile.particleCount {
            let seed = Double(index)
            // Sequências de baixa discrepância: espalham os pontos sem sorteio a cada quadro.
            let column = (seed * 0.618_034).truncatingRemainder(dividingBy: 1)
            let start = (seed * 0.754_878).truncatingRemainder(dividingBy: 1)
            let speed = 0.008 + 0.012 * column
            let rise = (start + time * speed).truncatingRemainder(dividingBy: 1)
            let diameter = 1.5 + 2.5 * start
            let x = size.width * CGFloat(column)
            let y = size.height * CGFloat(1 - rise)
            let dot = CGRect(x: x, y: y, width: CGFloat(diameter), height: CGFloat(diameter))
            let color = index.isMultiple(of: 2) ? NeonTheme.cyan : NeonTheme.violet
            let fade = sin(rise * .pi)
            context.fill(Path(ellipseIn: dot), with: .color(color.opacity(0.7 * fade * profile.glow)))
        }
    }
}
