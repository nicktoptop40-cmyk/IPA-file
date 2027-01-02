import SceneKit
import UIKit

/// O que envolve o usuário: cenário do Blender, panorama 360° ou a câmera real. Troca sem recarregar a cena.
@MainActor
final class EnvironmentStage {
    private let scene: SCNScene
    private var model: SCNNode?
    private var air: SCNNode?
    private var time: Float = 0
    private(set) var kind: EnvironmentKind?

    init(scene: SCNScene) {
        self.scene = scene
    }

    var isPassthrough: Bool { kind == .passthrough }

    func apply(_ value: EnvironmentKind) {
        guard value != kind else { return }
        kind = value
        for node in [model, air] { node?.removeFromParentNode() }
        model = nil
        air = nil
        if let node = ScenicEnvironment.node(value) {
            let small = ScenicEnvironment.small(value)
            scene.background.contents = small ?? UIColor.black
            // Os objetos da cena recebem a luz do próprio lugar.
            scene.lightingEnvironment.contents = small
            scene.lightingEnvironment.intensity = 1.6
            model = node
            air = ScenicEnvironment.air(value)
        } else {
            assert(ScenicEnvironment.file(value) == nil, "Cenário ausente: \(value.rawValue)")
            if value == .neonWhite || value == .night { model = SceneAssets.model("HomeEnvironment") }
            // Sem fundo, o que não é desenhado fica transparente e deixa ver a câmera.
            scene.background.contents = value == .passthrough ? nil : Panorama.image(value)
            scene.lightingEnvironment.contents = Panorama.image(.neonWhite)
            scene.lightingEnvironment.intensity = value == .neonWhite || value == .passthrough ? 1 : 0.5
        }
        for node in [model, air].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
    }

    /// Move a aurora, o fogo e a água.
    func advance(elapsed: Float) {
        guard let kind, ScenicEnvironment.file(kind) != nil else { return }
        time = (time + elapsed).truncatingRemainder(dividingBy: 3600)
        ScenicEnvironment.advance(model, time: time)
    }

    /// Veste uma cena com o cenário escolhido. Com a câmera real escolhida, vale o primeiro da lista.
    static func dress(_ scene: SCNScene, _ kind: EnvironmentKind) -> EnvironmentStage {
        let stage = EnvironmentStage(scene: scene)
        stage.apply(kind == .passthrough ? .oasis : kind)
        return stage
    }

    /// Próximo ambiente do botão de troca rápida. A foto só entra quando existe.
    static func next(after kind: EnvironmentKind, hasPhoto: Bool = EnvironmentPhoto.exists) -> EnvironmentKind {
        let options = EnvironmentKind.allCases.filter { $0 != .passthrough && ($0 != .photo || hasPhoto) }
        guard let index = options.firstIndex(of: kind) else { return options[0] }
        return options[(index + 1) % options.count]
    }
}

/// Foto 360° escolhida pelo usuário. Fica só no aparelho.
enum EnvironmentPhoto {
    private static let maximumWidth: CGFloat = 4096

    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "ambiente360.jpg")
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Panoramas maiores que a textura máxima são reduzidos.
    static func save(_ data: Data) -> Bool {
        guard let image = UIImage(data: data), image.size.width > 0 else { return false }
        let scale = min(maximumWidth / image.size.width, 1)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.88) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        return (try? small.write(to: url, options: .atomic)) != nil
    }
}

/// Panoramas 2:1 desenhados no aparelho, sem arquivos.
@MainActor
enum Panorama {
    private static var cache: (kind: EnvironmentKind, image: UIImage)?

    static func image(_ kind: EnvironmentKind) -> UIImage? {
        if kind == .photo {
            return UIImage(contentsOfFile: EnvironmentPhoto.url.path) ?? image(.aurora)
        }
        if let cache, cache.kind == kind { return cache.image }
        let result = draw(kind)
        cache = (kind, result)
        return result
    }

    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }

    private static func sky(_ kind: EnvironmentKind) -> [(UIColor, CGFloat)] {
        switch kind {
        case .neonWhite, .passthrough, .photo, .oasis, .chalet, .station:
            [(color(0.62, 0.78, 1), 0), (color(0.95, 0.97, 1), 0.52), (color(0.72, 0.66, 0.98), 1)]
        case .night:
            [(color(0.04, 0.04, 0.16), 0), (color(0.27, 0.18, 0.55), 0.52), (color(0.05, 0.05, 0.15), 1)]
        case .space:
            [(color(0.02, 0.03, 0.09), 0), (color(0.05, 0.04, 0.14), 0.52), (color(0.01, 0.02, 0.07), 1)]
        case .aurora:
            [(color(0.01, 0.03, 0.1), 0), (color(0.03, 0.14, 0.24), 0.48), (color(0.02, 0.05, 0.1), 0.52), (color(0.01, 0.02, 0.05), 1)]
        case .sunset:
            [(color(0.14, 0.12, 0.38), 0), (color(0.72, 0.28, 0.5), 0.36), (color(1, 0.62, 0.35), 0.495),
             (color(0.2, 0.1, 0.26), 0.505), (color(0.05, 0.03, 0.12), 1)]
        }
    }

    private static func draw(_ kind: EnvironmentKind) -> UIImage {
        let isPlain = kind == .neonWhite
        let size = isPlain ? CGSize(width: 256, height: 128) : CGSize(width: 2048, height: 1024)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            fill(context, stops: sky(kind), from: .zero, to: CGPoint(x: 0, y: size.height))
            guard !isPlain else { return }
            // Sequência fixa: o céu é o mesmo em toda abertura.
            var random = SeededRandom(seed: 7)
            if kind != .sunset { stars(context, size: size, random: &random, lowest: kind == .space ? 1 : 0.5) }
            if kind == .aurora { aurora(context, size: size, random: &random) }
            if kind == .sunset { sun(context, size: size) }
            if kind == .space { space(context, size: size, random: &random) }
        }
    }

    private static func fill(_ context: CGContext, stops: [(UIColor, CGFloat)], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops.map(\.0.cgColor) as CFArray, locations: stops.map(\.1)
        ) else { return }
        context.drawLinearGradient(gradient, start: from, end: to, options: [])
    }

    private static func stars(_ context: CGContext, size: CGSize, random: inout SeededRandom, lowest: CGFloat) {
        for _ in 0..<900 {
            let y = random.next(in: 0...1) * lowest
            // Perto dos polos o panorama estica na horizontal.
            let stretch = 1 / max(sin(y * .pi), 0.15)
            let radius = random.next(in: 0.4...1.5)
            UIColor.white.withAlphaComponent(random.next(in: 0.25...0.95)).setFill()
            context.fillEllipse(in: CGRect(
                x: random.next(in: 0...1) * size.width, y: y * size.height, width: radius * 2 * stretch, height: radius * 2
            ))
        }
    }

    private static func aurora(_ context: CGContext, size: CGSize, random: inout SeededRandom) {
        context.saveGState()
        context.setBlendMode(.plusLighter)
        let bands = [(color(0.1, 1, 0.62), 0.40, 1.0), (color(0.1, 0.75, 1), 0.34, 2.0), (color(0.62, 0.25, 1), 0.28, 3.0)] as [(UIColor, CGFloat, CGFloat)]
        for (tint, height, waves) in bands {
            let phase = random.next(in: 0...6)
            for step in stride(from: 0, to: size.width, by: 4) {
                // Ondas inteiras em volta: a emenda do panorama não aparece.
                let turn = step / size.width * 2 * .pi
                let wave = sin(turn * waves + phase) * 0.045 + sin(turn * (waves * 2 + 3) + phase * 2) * 0.018
                let base = (height + wave) * size.height
                let length = size.height * (0.14 + 0.05 * sin(turn * 11 + phase))
                let strength = 0.16 + 0.1 * sin(turn * (waves + 4) + phase)
                context.saveGState()
                context.clip(to: CGRect(x: step, y: base - length, width: 4, height: length * 1.15))
                fill(context, stops: [(tint.withAlphaComponent(0), 0), (tint.withAlphaComponent(strength), 0.86), (tint.withAlphaComponent(0), 1)],
                     from: CGPoint(x: step, y: base - length), to: CGPoint(x: step, y: base + length * 0.15))
                context.restoreGState()
            }
        }
        context.restoreGState()
    }

    /// Nebulosas e um planeta com anel, à esquerda de quem olha para a frente.
    private static func space(_ context: CGContext, size: CGSize, random: inout SeededRandom) {
        context.saveGState()
        context.setBlendMode(.plusLighter)
        let tints = [color(0.45, 0.16, 1), color(0, 0.6, 1), color(1, 0.2, 0.6)]
        for index in 0..<42 {
            // Faixa inclinada, como a Via Láctea. Fica longe das bordas, para a emenda não aparecer.
            let x = random.next(in: 0.16...0.84)
            let center = CGPoint(x: x * size.width, y: (0.44 + 0.13 * sin(x * 7) + random.next(in: -0.05...0.05)) * size.height)
            glow(context, tints[index % 3].withAlphaComponent(0.13), at: center, radius: random.next(in: 0.09...0.2) * size.height)
        }
        context.restoreGState()

        let planet = CGPoint(x: size.width * 0.36, y: size.height * 0.36)
        let radius = size.height * 0.055
        glow(context, color(0.3, 0.7, 1, 0.4), at: planet, radius: radius * 1.7)
        let ring = CGRect(x: planet.x - radius * 1.9, y: planet.y - radius * 0.42, width: radius * 3.8, height: radius * 0.84)
        func drawRing(front: Bool) {
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: front ? planet.y : 0, width: size.width, height: front ? size.height : planet.y))
            context.setStrokeColor(color(0.75, 0.6, 1, 0.85).cgColor)
            context.setLineWidth(radius * 0.14)
            context.strokeEllipse(in: ring)
            context.restoreGState()
        }
        drawRing(front: false)
        context.saveGState()
        context.addEllipse(in: CGRect(x: planet.x - radius, y: planet.y - radius, width: radius * 2, height: radius * 2))
        context.clip()
        fill(context, stops: [(color(0.55, 0.9, 1), 0), (color(0.25, 0.3, 0.9), 0.5), (color(0.05, 0.03, 0.2), 1)],
             from: CGPoint(x: planet.x - radius, y: planet.y - radius), to: CGPoint(x: planet.x + radius, y: planet.y + radius))
        context.restoreGState()
        drawRing(front: true)
    }

    private static func glow(_ context: CGContext, _ tint: UIColor, at center: CGPoint, radius: CGFloat) {
        let colors = [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    private static func sun(_ context: CGContext, size: CGSize) {
        // O centro do panorama fica à frente do usuário.
        let center = CGPoint(x: size.width / 2, y: size.height * 0.455)
        let colors = [color(1, 0.96, 0.8).cgColor, color(1, 0.75, 0.45, 0.75).cgColor, color(1, 0.5, 0.4, 0).cgColor] as CFArray
        guard let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.16, 1]) else { return }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: size.width, height: size.height / 2))
        context.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.height * 0.3, options: [])
        context.restoreGState()
    }
}

/// Gerador simples e repetível (xorshift).
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return range.lowerBound + CGFloat(state % 100_000) / 99_999 * (range.upperBound - range.lowerBound)
    }
}
