import SceneKit
import UIKit

/// Carrega os USDZ do Blender uma vez e entrega cópias que compartilham a geometria.
@MainActor
enum SceneAssets {
    private struct MaterialSpec: Decodable {
        var color: [CGFloat]
        var emission: CGFloat
    }

    private static var models: [String: SCNNode] = [:]
    private static let palette: [String: MaterialSpec] = {
        guard let url = Bundle.main.url(forResource: "materials", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: MaterialSpec].self, from: data)) ?? [:]
    }()

    static func model(_ name: String) -> SCNNode {
        if let cached = models[name] { return cached.clone() }
        let container = SCNNode()
        container.name = name
        // Modelo trazido pelo usuário primeiro; se ele não abrir, vale o do app.
        let files = [GorillaPack.url(for: name), Bundle.main.url(forResource: name, withExtension: "usdz")]
        let scenes = files.lazy.compactMap { $0 }.compactMap { try? SCNScene(url: $0, options: nil) }
        if let scene = scenes.first {
            for child in scene.rootNode.childNodes {
                container.addChildNode(child)
            }
        } else {
            assertionFailure("Modelo ausente: \(name).usdz")
        }
        container.enumerateHierarchy { node, _ in
            node.geometry?.materials.forEach { brighten($0) }
        }
        models[name] = container
        return container.clone()
    }

    /// Descarta a cópia em memória, para ler o arquivo de novo.
    static func forget(_ name: String) { models[name] = nil }

    /// Copia uma peça do modelo, já na orientação do SceneKit e com a origem no próprio pivô.
    static func part(_ part: String, of name: String) -> SCNNode {
        let container = SCNNode()
        container.name = part
        guard let source = model(name).childNode(withName: part, recursively: true) else {
            assertionFailure("Peça ausente: \(part) em \(name)")
            return container
        }
        let transform = source.simdWorldTransform
        let copy = source.clone()
        copy.simdTransform = transform
        copy.simdPosition = .zero
        container.addChildNode(copy)
        return container
    }

    static func image(_ name: String, _ fileExtension: String) -> UIImage? {
        Bundle.main.url(forResource: name, withExtension: fileExtension)
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }

    /// Os neons ignoram a iluminação da cena para manter a cor saturada.
    private static func brighten(_ material: SCNMaterial) {
        guard let name = material.name,
              let key = palette.keys.first(where: { name.contains($0) }),
              let spec = palette[key], spec.emission > 0, spec.color.count == 3,
              let space = CGColorSpace(name: CGColorSpace.linearSRGB) else { return }
        let components = spec.color.map { min($0 * spec.emission, 1) } + [1]
        guard let color = CGColor(colorSpace: space, components: components) else { return }
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(cgColor: color)
        material.emission.contents = UIColor.black
    }
}

/// Céu, luz ambiente e neblina de uma cena.
enum SkyStyle {
    case white, night, space

    var colors: [UIColor] {
        switch self {
        case .white:
            [UIColor(red: 0.62, green: 0.78, blue: 1, alpha: 1), UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1),
             UIColor(red: 0.72, green: 0.66, blue: 0.98, alpha: 1)]
        case .night:
            [UIColor(red: 0.04, green: 0.04, blue: 0.16, alpha: 1), UIColor(red: 0.27, green: 0.18, blue: 0.55, alpha: 1),
             UIColor(red: 0.05, green: 0.05, blue: 0.15, alpha: 1)]
        case .space:
            [UIColor(red: 0.02, green: 0.03, blue: 0.09, alpha: 1), UIColor(red: 0.05, green: 0.04, blue: 0.14, alpha: 1),
             UIColor(red: 0.01, green: 0.02, blue: 0.07, alpha: 1)]
        }
    }

    @MainActor
    func makeScene() -> SCNScene {
        let scene = SCNScene()
        let sky = gradient()
        scene.background.contents = sky
        scene.lightingEnvironment.contents = self == .white ? sky : SkyStyle.white.gradient()
        scene.lightingEnvironment.intensity = self == .white ? 1.0 : 0.45

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = self == .white ? 450 : 700
        sun.color = UIColor(red: 0.93, green: 0.95, blue: 1, alpha: 1)
        let node = SCNNode()
        node.light = sun
        node.simdEulerAngles = SIMD3(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(node)
        return scene
    }

    /// Imagem 2:1, tratada pelo SceneKit como panorama esférico.
    private func gradient() -> UIImage {
        let size = CGSize(width: 256, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cgColors = colors.map(\.cgColor) as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cgColors, locations: [0, 0.52, 1]
            ) else { return }
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: []
            )
        }
    }
}
