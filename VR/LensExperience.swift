import SceneKit

/// Cena de calibração: linhas retas e profundidades conhecidas para conferir a lente.
@MainActor
final class LensExperience: Experience {
    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 60)
    private let title = TextPanel(width: 1.5, height: 0.4, fontSize: 60)

    init() {
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        let ink = UIColor(red: 0.08, green: 0.1, blue: 0.3, alpha: 1)
        let cyan = UIColor(red: 0, green: 0.55, blue: 0.95, alpha: 1)
        for step in -6...6 {
            let offset = Float(step) * 0.5
            let color = step == 0 ? cyan : ink
            add(SCNBox(width: 0.02, height: 6, length: 0.02, chamferRadius: 0), color, SIMD3(offset, 1.6, -3))
            add(SCNBox(width: 6, height: 0.02, length: 0.02, chamferRadius: 0), color, SIMD3(0, 1.6 + offset, -3))
        }
        let violet = UIColor(red: 0.45, green: 0.2, blue: 1, alpha: 1)
        for (x, z) in [(-0.55, -1.1), (0, -1.8), (0.55, -2.5)] as [(Float, Float)] {
            add(SCNSphere(radius: 0.09), violet, SIMD3(x, 1.25, z))
        }
        title.node.simdPosition = SIMD3(0, 2.2, -2.4)
        scene.rootNode.addChildNode(title.node)
        title.show("As linhas devem parecer retas\ne formar uma única imagem")
    }

    func update(_ frame: FrameContext) {}

    private func add(_ geometry: SCNGeometry, _ color: UIColor, _ position: SIMD3<Float>) {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = 0.4
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        scene.rootNode.addChildNode(node)
    }
}
