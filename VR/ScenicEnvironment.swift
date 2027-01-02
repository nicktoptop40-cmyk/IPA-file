import ImageIO
import SceneKit
import UIKit

/// Cenário modelado no Blender: um panorama renderizado, projetado sobre a malha do que está perto.
///
/// A luz, as sombras e os reflexos já vêm calculados na imagem. A malha devolve a profundidade:
/// cada olho vê o piso, as plantas e os móveis de um ponto diferente, sem custo de iluminação.
@MainActor
enum ScenicEnvironment {
    /// De onde o panorama foi renderizado: os olhos do usuário.
    static let eye = SIMD3<Float>(0, 1.6, 0)
    /// Raio do céu. As cenas que o usam precisam enxergar além disto.
    static let radius: CGFloat = 120

    private static var cache: (kind: EnvironmentKind, node: SCNNode)?

    static func file(_ kind: EnvironmentKind) -> String? {
        switch kind {
        case .oasis: "Oasis"
        case .chalet: "Chale"
        case .station: "Estacao"
        default: nil
        }
    }

    /// Só o cenário em uso fica na memória.
    static func node(_ kind: EnvironmentKind) -> SCNNode? {
        if let cache, cache.kind == kind { return cache.node.clone() }
        guard let file = file(kind), let url = Bundle.main.url(forResource: file, withExtension: "jpg"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        let material = material(image, kind: kind)
        let root = SCNNode()
        root.name = file + "Environment"
        let sky = SCNSphere(radius: radius)
        sky.segmentCount = 64
        sky.materials = [material]
        let far = SCNNode(geometry: sky)
        far.simdPosition = eye
        root.addChildNode(far)
        if let mesh = Bundle.main.url(forResource: file + "Perto", withExtension: "bin").flatMap({ try? Data(contentsOf: $0) }),
           let geometry = geometry(mesh) {
            geometry.materials = [material]
            let near = SCNNode(geometry: geometry)
            near.name = "Perto"
            root.addChildNode(near)
        }
        cache = (kind, root)
        return root.clone()
    }

    /// Versão pequena, para iluminar os objetos e para os botões. O JPEG é lido já reduzido.
    static func small(_ kind: EnvironmentKind, width: Int = 512) -> UIImage? {
        guard let file = file(kind), let url = Bundle.main.url(forResource: file, withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: width,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// "CEN1", nº de pontos, nº de triângulos, pontos em f32 e índices em u32, já nos eixos do SceneKit.
    static func geometry(_ data: Data) -> SCNGeometry? {
        guard data.count > 12, data.prefix(4) == Data("CEN1".utf8) else { return nil }
        let (points, faces) = data.withUnsafeBytes { bytes in
            (Int(bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)), Int(bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)))
        }
        guard points > 0, faces > 0, points < 4_000_000, faces < 4_000_000, data.count == 12 + points * 12 + faces * 12 else { return nil }
        let start = data.startIndex + 12
        let middle = start + points * 12
        let source = SCNGeometrySource(
            data: Data(data[start..<middle]), semantic: .vertex, vectorCount: points, usesFloatComponents: true,
            componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12
        )
        let element = SCNGeometryElement(
            data: Data(data[middle...]), primitiveType: .triangles, primitiveCount: faces, bytesPerIndex: 4
        )
        return SCNGeometry(sources: [source], elements: [element])
    }

    /// Avança o que se mexe: aurora, fogo e água.
    static func advance(_ root: SCNNode?, time: Float) {
        // A esfera e a malha dividem o mesmo material.
        root?.childNodes.first?.geometry?.firstMaterial?.setValue(NSNumber(value: time), forKey: "clock")
    }

    private static func material(_ image: UIImage, kind: EnvironmentKind) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.shaderModifiers = [.fragment: projection]
        let panorama = SCNMaterialProperty(contents: image)
        panorama.mipFilter = .none
        material.setValue(panorama, forKey: "panorama")
        material.setValue(NSNumber(value: 0), forKey: "clock")
        let life: Float = switch kind {
        case .oasis: 1
        case .chalet: 2
        default: 0
        }
        material.setValue(NSNumber(value: life), forKey: "life")
        return material
    }

    /// Cada ponto do mundo recebe a cor que o panorama tem naquela direção.
    private static let projection = """
    #pragma arguments
    texture2d<float> panorama;
    float clock;
    float life;
    #pragma body
    constexpr sampler smooth(coord::normalized, s_address::repeat, t_address::clamp_to_edge, filter::linear);
    float3 place = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float3 ray = normalize(place - float3(0.0, 1.6, 0.0));
    float2 uv = float2(0.5 + atan2(ray.x, -ray.z) / 6.2831853, acos(clamp(ray.y, -1.0, 1.0)) / 3.14159265);
    float gain = 1.0;
    if (life > 1.5) {
        // A aurora ondula devagar, só no céu aberto entre os beirais.
        float open = (1.0 - smoothstep(0.24, 0.33, uv.y)) * (1.0 - smoothstep(0.17, 0.25, abs(uv.x - 0.5)));
        uv.x += open * 0.005 * sin(clock * 0.45 + uv.y * 22.0);
        gain += open * 0.16 * sin(clock * 0.7 + uv.x * 34.0);
        // O fogo treme e a luz dele também.
        float2 fire = (uv - float2(0.645, 0.585)) * float2(2.0, 1.0);
        float flicker = sin(clock * 11.0) * 0.5 + sin(clock * 17.3 + 1.0) * 0.3 + sin(clock * 6.1) * 0.4;
        gain += 0.16 * flicker * exp(-dot(fire, fire) * 90.0);
    } else if (life > 0.5) {
        // Ondas curtas no espelho d'água.
        float2 pool = (uv - float2(0.5, 0.588)) / float2(0.042, 0.016);
        float wet = 1.0 - smoothstep(0.6, 1.0, length(pool));
        uv.y += wet * 0.0011 * sin(clock * 1.9 + uv.y * 900.0 + sin(uv.x * 260.0 + clock));
        gain += wet * 0.10 * sin(clock * 2.3 + uv.y * 1300.0 + uv.x * 420.0);
    }
    _output.color = float4(panorama.sample(smooth, uv, level(0.0)).rgb * gain, 1.0);
    """

    // MARK: Ar

    /// Poeira dourada, neve ou partículas em suspensão: dão escala e vida ao espaço.
    static func air(_ kind: EnvironmentKind) -> SCNNode? {
        let system = SCNParticleSystem()
        system.particleImage = dot
        system.blendMode = .additive
        system.loops = true
        system.isAffectedByGravity = false
        let node = SCNNode()
        switch kind {
        case .oasis, .station:
            let isOasis = kind == .oasis
            system.emitterShape = SCNBox(width: 7, height: 2.6, length: 7, chamferRadius: 0)
            system.birthRate = isOasis ? 14 : 7
            system.particleLifeSpan = 9
            system.particleSize = isOasis ? 0.007 : 0.004
            system.particleSizeVariation = 0.004
            system.particleVelocity = 0.06
            system.particleVelocityVariation = 0.05
            system.particleColor = isOasis ? UIColor(red: 1, green: 0.74, blue: 0.36, alpha: 0.75) : UIColor(white: 0.9, alpha: 0.35)
            node.simdPosition = SIMD3(0, 1.7, -1)
        case .chalet:
            // Neva só depois do guarda-corpo: o teto cobre a varanda.
            system.emitterShape = SCNBox(width: 30, height: 0.5, length: 12, chamferRadius: 0)
            system.birthRate = 150
            system.particleLifeSpan = 9
            system.particleSize = 0.022
            system.particleSizeVariation = 0.014
            system.emittingDirection = SCNVector3(0.15, -1, 0.05)
            system.spreadingAngle = 14
            system.particleVelocity = 0.95
            system.particleVelocityVariation = 0.3
            system.particleColor = UIColor(red: 0.8, green: 0.88, blue: 1, alpha: 0.7)
            node.simdPosition = SIMD3(0, 7, -11.5)
        default:
            return nil
        }
        system.birthDirection = kind == .chalet ? .constant : .random
        system.warmupDuration = 9
        let fade = CAKeyframeAnimation()
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.2, 0.8, 1]
        system.propertyControllers = [.opacity: SCNParticlePropertyController(animation: fade)]
        node.addParticleSystem(system)
        return node
    }

    private static let dot: UIImage = {
        let size = CGSize(width: 32, height: 32)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
            let center = CGPoint(x: 16, y: 16)
            renderer.cgContext.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: 16, options: [])
        }
    }()
}
