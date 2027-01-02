import SceneKit
import UIKit

/// Tempos da abertura, separados do desenho para poderem ser testados.
struct IntroTimeline: Equatable {
    static let length: Float = 5
    private(set) var time: Float = 0

    var isFinished: Bool { time >= Self.length }

    mutating func advance(_ elapsed: Float) { time = min(time + max(elapsed, 0), Self.length) }

    /// Pula para o portal se abrindo, sem cortar a cena de uma vez.
    mutating func skip() { time = max(time, 3.3) }

    private static func ease(_ value: Float) -> Float {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Controles chegando pelos lados.
    var arrival: Float { Self.ease((time - 0.5) / 1.5) }
    var logo: Float { Self.ease((time - 1.0) / 0.9) * (1 - leaving) }
    var leaving: Float { Self.ease((time - 3.2) / 0.5) }
    /// Ângulo do portal, em radianos: de fechado até passar pelas costas.
    var gate: Float {
        let x = min(max((time - 3.3) / (Self.length - 3.3), 0), 1)
        return x * x * 3.5
    }
}

/// Abertura do Modo VR: o escuro, os controles que chegam, a marca e um portal que se abre para o cenário.
@MainActor
final class IntroSequence {
    let node = SCNNode()
    private(set) var timeline = IntroTimeline()
    private let shell = SCNMaterial()
    private let logo = SCNNode()
    private let rings: [SCNNode]
    private let controllers: [(hand: Hand, node: SCNNode)]
    private var clock: Float = 0

    init() {
        rings = [0.62, 0.68].map { radius in
            let ring = SCNTorus(ringRadius: radius, pipeRadius: 0.0035)
            ring.ringSegmentCount = 96
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = radius < 0.65 ? NeonUIColor.cyan : NeonUIColor.violet
            ring.materials = [material]
            return SCNNode(geometry: ring)
        }
        controllers = Hand.allCases.map { ($0, SceneAssets.model($0 == .left ? "LeftController" : "RightController")) }

        let sphere = SCNSphere(radius: 8)
        sphere.segmentCount = 48
        shell.lightingModel = .constant
        shell.cullMode = .front
        shell.blendMode = .alpha
        shell.transparency = 0.999
        shell.readsFromDepthBuffer = false
        shell.writesToDepthBuffer = false
        shell.shaderModifiers = [.fragment: Self.portal]
        shell.setValue(NSNumber(value: 0), forKey: "gate")
        shell.setValue(NSNumber(value: 0), forKey: "clock")
        sphere.materials = [shell]
        let cover = SCNNode(geometry: sphere)
        cover.renderingOrder = 400
        node.addChildNode(cover)

        let plane = SCNPlane(width: 1.5, height: 0.42)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = Self.drawLogo()
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        plane.materials = [material]
        logo.geometry = plane
        logo.renderingOrder = 402
        logo.simdPosition = SIMD3(0, 0.02, -2.1)
        node.addChildNode(logo)

        for ring in rings {
            ring.renderingOrder = 401
            ring.simdPosition = SIMD3(0, 0.02, -2.15)
            node.addChildNode(ring)
        }
        for (_, model) in controllers {
            // O modelo é compartilhado com as mãos: muda a ordem dos nós, nunca os materiais.
            model.enumerateHierarchy { child, _ in child.renderingOrder = 403 }
            model.simdScale = SIMD3(repeating: 2.1)
            node.addChildNode(model)
        }
        apply()
    }

    var isFinished: Bool { timeline.isFinished }

    /// Devolve os sons que começam neste quadro.
    func update(elapsed: Float, isSkipping: Bool) -> SoundEffect? {
        let before = timeline.time
        clock += elapsed
        timeline.advance(elapsed)
        if isSkipping { timeline.skip() }
        #if DEBUG
        // As capturas do CI param a abertura em um instante.
        if let freeze = LaunchOptions.introTime { timeline = IntroTimeline(); timeline.advance(freeze) }
        #endif
        apply()
        if before < 0.5, timeline.time >= 0.5 { return .intro }
        return before < 3.3 && timeline.time >= 3.3 ? .portal : nil
    }

    private func apply() {
        shell.setValue(NSNumber(value: timeline.gate), forKey: "gate")
        shell.setValue(NSNumber(value: clock), forKey: "clock")
        let (arrival, leaving) = (timeline.arrival, timeline.leaving)
        logo.opacity = CGFloat(timeline.logo)
        logo.simdScale = SIMD3(repeating: 0.9 + 0.1 * timeline.logo + 0.5 * leaving)
        for (index, ring) in rings.enumerated() {
            let way: Float = index == 0 ? 1 : -1
            ring.opacity = CGFloat(arrival * (1 - leaving))
            ring.simdScale = SIMD3(repeating: 0.6 + 0.9 * arrival + 2 * leaving)
            ring.simdEulerAngles = SIMD3(.pi / 2 + 0.35 * sin(clock * 0.6 * way), 0.3 * way * cos(clock * 0.5), 0)
        }
        for (hand, model) in controllers {
            let side = hand.side
            model.opacity = CGFloat(min(arrival * 2, 1) * (1 - leaving))
            model.simdPosition = SIMD3(side * (1.9 - 1.5 * arrival), -0.34 + 0.015 * sin(clock * 1.6 + side), -1.35 + 0.5 * leaving)
            let turn = simd_quatf(angle: side * (-0.35 + 3.4 * (1 - arrival)), axis: SIMD3(0, 1, 0))
            model.simdOrientation = turn * simd_quatf(angle: 0.75, axis: SIMD3(1, 0, 0))
        }
    }

    private static func drawLogo() -> UIImage {
        let size = CGSize(width: 1500, height: 420)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let center = NSMutableParagraphStyle()
            center.alignment = .center
            let glow = NSShadow()
            glow.shadowColor = NeonUIColor.cyan.withAlphaComponent(0.9)
            glow.shadowBlurRadius = 34
            glow.shadowOffset = .zero
            ("VR BOX OS" as NSString).draw(in: CGRect(x: 0, y: 70, width: size.width, height: 210), withAttributes: [
                .font: UIFont.systemFont(ofSize: 168, weight: .heavy), .foregroundColor: UIColor.white, .kern: 14,
                .paragraphStyle: center, .shadow: glow
            ])
            ("olhe para a frente" as NSString).draw(in: CGRect(x: 0, y: 300, width: size.width, height: 70), withAttributes: [
                .font: UIFont.systemFont(ofSize: 50, weight: .medium), .foregroundColor: UIColor(white: 0.85, alpha: 1), .kern: 6,
                .paragraphStyle: center
            ])
        }
    }

    /// Escuro com poeira de estrelas, e um buraco de borda acesa que cresce à frente.
    private static let portal = """
    #pragma arguments
    float gate;
    float clock;
    #pragma body
    float3 place = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float3 ray = normalize(place - float3(0.0, 1.6, 0.0));
    float turn = atan2(ray.y, ray.x);
    float away = acos(clamp(-ray.z, -1.0, 1.0));
    float edge = gate + (0.035 * sin(turn * 5.0 + clock * 2.0) + 0.02 * sin(turn * 11.0 - clock * 3.1)) * saturate(gate * 3.0);
    float gap = away - edge;
    float lit = step(0.001, gate);
    float3 color = mix(float3(0.010, 0.014, 0.040), float3(0.002, 0.002, 0.008), saturate(away / 2.2));
    float3 cell = floor(ray * 70.0);
    float dust = fract(sin(dot(cell, float3(12.99, 78.23, 37.72))) * 43758.5453);
    float3 inside = fract(ray * 70.0) - 0.5;
    color += step(0.988, dust) * (1.0 - smoothstep(0.05, 0.32, length(inside))) * (0.45 + 0.35 * sin(clock * 2.0 + dust * 900.0));
    float3 tint = mix(float3(0.0, 0.62, 1.0), float3(0.45, 0.12, 1.0), 0.5 + 0.5 * sin(turn * 2.0 + clock));
    color += lit * (tint * 1.6 * exp(-max(gap, 0.0) * 9.0) + float3(0.9, 0.97, 1.0) * exp(-max(gap, 0.0) * 55.0));
    float alpha = mix(1.0, smoothstep(0.0, 0.02, gap), lit);
    _output.color = float4(color * alpha, alpha);
    """
}
