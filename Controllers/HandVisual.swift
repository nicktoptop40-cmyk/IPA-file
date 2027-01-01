import SceneKit
import UIKit

enum HandColor {
    static func main(_ hand: Hand) -> UIColor {
        hand == .left ? UIColor(red: 0, green: 0.86, blue: 1, alpha: 1) : UIColor(red: 0.72, green: 0.3, blue: 1, alpha: 1)
    }
}

/// Uma mão desenhada na cena, nos estilos silhueta ou esqueleto.
///
/// A silhueta usa quatro passadas sobre a mesma malha:
/// 1. só profundidade, para as partes sobrepostas não aparecerem umas através das outras;
/// 2. preenchimento translúcido com borda clara;
/// 3. a malha inflada vista por dentro, que vira o contorno neon;
/// 4. outra, maior e translúcida, que vira o brilho. Cobre um pouco o fundo, para a cor aparecer também no branco.
@MainActor
final class HandVisual {
    private enum Pass: CaseIterable {
        case depth, fill, outline, glow
    }

    let root = SCNNode()
    private let hand: Hand
    private let materials: [Pass: SCNMaterial]
    private let nodes: [Pass: SCNNode]
    private var mesh = HandMesh()
    private var elements: [HandStyle: SCNGeometryElement] = [:]
    private var style: HandStyle?
    private let ring = SCNNode()
    private let ringMaterial = SCNMaterial()
    private let burst = SCNParticleSystem()
    private let burstNode = SCNNode()
    private var wasPressed = false
    private var energy: Float = 0

    init(_ hand: Hand) {
        self.hand = hand
        var materials: [Pass: SCNMaterial] = [:]
        var nodes: [Pass: SCNNode] = [:]
        for (order, pass) in Pass.allCases.enumerated() {
            materials[pass] = SCNMaterial()
            let node = SCNNode()
            node.renderingOrder = 200 + order
            node.castsShadow = false
            nodes[pass] = node
        }
        self.materials = materials
        self.nodes = nodes
        nodes.values.forEach(root.addChildNode)
        root.name = hand == .left ? "LeftHand" : "RightHand"
        buildRing()
        buildBurst()
        root.isHidden = true
    }

    func hide() {
        root.isHidden = true
        wasPressed = false
        energy = 0
    }

    func update(_ tracked: TrackedHand, style: HandStyle, scale: Float, elapsed: Float) {
        guard tracked.joints.count == HandJoint.allCases.count, style != .controllers else {
            hide()
            return
        }
        root.isHidden = false
        if self.style != style { apply(style) }

        // A mão acende conforme os dedos se aproximam e fica branca ao segurar.
        let isPressed = tracked.isPinching || tracked.isFist
        let goal = isPressed ? 1 : tracked.pinchStrength * 0.55
        energy += (goal - energy) * (1 - exp(-18 * elapsed))
        paint()

        let bones = style == .silhouette ? HandMesh.flesh : HandMesh.skeleton
        mesh.rebuild(joints: tracked.joints, bones: bones, jointRadius: style == .silhouette ? nil : 0.0042, scale: scale)
        show(style: style, boneCount: bones.count)

        let pinch = (tracked.joints[.thumbTip] + tracked.joints[.indexTip]) / 2
        if isPressed, !wasPressed {
            burstNode.simdPosition = tracked.isPinching ? pinch : tracked.pose.position
            burstNode.addParticleSystem(burst)
        }
        wasPressed = isPressed
        placeRing(tracked)
    }

    // MARK: Malha

    private func show(style: HandStyle, boneCount: Int) {
        let element = elements[style] ?? SCNGeometryElement(
            indices: HandMesh.indices(boneCount: boneCount), primitiveType: .triangles
        )
        elements[style] = element
        let sources = [
            SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0) }),
            SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0) })
        ]
        for (pass, node) in nodes {
            guard let material = materials[pass] else { continue }
            let geometry = SCNGeometry(sources: sources, elements: [element])
            geometry.materials = [material]
            node.geometry = geometry
        }
    }

    // MARK: Materiais

    /// Empurra cada ponto para fora pela normal. Metros.
    private static let inflate = """
    #pragma arguments
    float inflate;
    #pragma body
    _geometry.position.xyz += _geometry.normal * inflate;
    """

    /// Borda mais clara que o centro, como vidro.
    private static let rim = """
    #pragma arguments
    float4 rimColor;
    float fillAlpha;
    #pragma transparent
    #pragma body
    float facing = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    float edge = pow(1.0 - facing, 2.2);
    float alpha = saturate(fillAlpha + edge * 0.75);
    _output.color = float4(mix(_surface.diffuse.rgb, rimColor.rgb, edge) * alpha, alpha);
    """

    /// Some suavemente para fora: as faces de trás ficam de perfil na borda.
    private static let halo = """
    #pragma arguments
    float4 glowColor;
    float glowPower;
    #pragma transparent
    #pragma body
    float facing = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
    float glow = saturate(pow(facing, 1.6) * glowPower);
    _output.color = float4(glowColor.rgb * glow, glow * 0.75);
    """

    private func apply(_ style: HandStyle) {
        self.style = style
        let isSolid = style == .silhouette
        for (pass, material) in materials {
            material.lightingModel = .constant
            material.readsFromDepthBuffer = true
            material.writesToDepthBuffer = pass == .depth || pass == .outline
            material.isDoubleSided = false
            switch pass {
            case .depth:
                material.colorBufferWriteMask = []
            case .fill:
                material.blendMode = .alpha
                material.shaderModifiers = [.fragment: Self.rim]
                material.setValue(NSNumber(value: isSolid ? 0.42 : 0.95), forKey: "fillAlpha")
            case .outline:
                material.cullMode = .front
                material.shaderModifiers = [.geometry: Self.inflate]
                material.setValue(NSNumber(value: isSolid ? 0.0013 : 0.0005), forKey: "inflate")
            case .glow:
                material.cullMode = .front
                material.blendMode = .alpha
                material.shaderModifiers = [.geometry: Self.inflate, .fragment: Self.halo]
                material.setValue(NSNumber(value: isSolid ? 0.0085 : 0.0045), forKey: "inflate")
            }
        }
    }

    private func paint() {
        let base = HandColor.main(hand)
        let bright = Self.mix(base, .white, CGFloat(energy) * 0.75)
        materials[.fill]?.diffuse.contents = style == .skeleton
            ? bright : Self.mix(UIColor(red: 0.03, green: 0.05, blue: 0.16, alpha: 1), base, 0.22 + CGFloat(energy) * 0.3)
        materials[.fill]?.setValue(Self.vector(bright), forKey: "rimColor")
        materials[.outline]?.diffuse.contents = bright
        materials[.glow]?.setValue(Self.vector(base), forKey: "glowColor")
        materials[.glow]?.setValue(NSNumber(value: 0.5 + energy * 0.7), forKey: "glowPower")
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ amount: CGFloat) -> UIColor {
        let (x, y) = (vector(a), vector(b))
        let t = Float(amount)
        return UIColor(
            red: CGFloat(x.x + (y.x - x.x) * t), green: CGFloat(x.y + (y.y - x.y) * t), blue: CGFloat(x.z + (y.z - x.z) * t), alpha: 1
        )
    }

    private static func vector(_ color: UIColor) -> SCNVector4 {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SCNVector4(r, g, b, a)
    }

    // MARK: Anel do menu e partículas

    /// Anel que se fecha sobre a palma enquanto a mão aberta espera pelo menu.
    private func buildRing() {
        let torus = SCNTorus(ringRadius: 0.05, pipeRadius: 0.0016)
        torus.ringSegmentCount = 48
        torus.pipeSegmentCount = 8
        ringMaterial.lightingModel = .constant
        ringMaterial.diffuse.contents = UIColor.white
        ringMaterial.readsFromDepthBuffer = false
        torus.materials = [ringMaterial]
        ring.geometry = torus
        ring.renderingOrder = 210
        ring.isHidden = true
        root.addChildNode(ring)
    }

    private func placeRing(_ tracked: TrackedHand) {
        ring.isHidden = tracked.menuProgress <= 0.02
        guard !ring.isHidden else { return }
        ring.simdPosition = tracked.pose.position
        // O eixo do toro é Y; o da palma é X.
        ring.simdOrientation = tracked.pose.orientation * simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1))
        ring.simdScale = SIMD3(repeating: 1.5 - 0.9 * tracked.menuProgress)
        ringMaterial.diffuse.contents = Self.mix(HandColor.main(hand), .white, CGFloat(tracked.menuProgress))
    }

    private func buildBurst() {
        burst.loops = false
        burst.emissionDuration = 0.04
        burst.birthRate = 420
        burst.particleLifeSpan = 0.32
        burst.particleLifeSpanVariation = 0.1
        burst.particleVelocity = 0.16
        burst.particleVelocityVariation = 0.08
        burst.spreadingAngle = 180
        burst.dampingFactor = 2.5
        burst.particleSize = 0.0026
        burst.particleSizeVariation = 0.0012
        burst.particleColor = HandColor.main(hand)
        burst.particleImage = Self.spark
        burst.blendMode = .additive
        burst.isLightingEnabled = false
        burst.emitterShape = SCNSphere(radius: 0.004)
        burstNode.renderingOrder = 211
        root.addChildNode(burstNode)
    }

    private static let spark: UIImage = {
        let size = CGSize(width: 32, height: 32)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
            context.cgContext.drawRadialGradient(
                gradient, startCenter: CGPoint(x: 16, y: 16), startRadius: 0, endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: []
            )
        }
    }()
}
