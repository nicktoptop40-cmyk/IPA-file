import SceneKit

/// Space Explorer: a nave segue o olhar.
@MainActor
final class SpaceExperience: Experience {
    let scene = SkyStyle.space.makeScene()
    let rig = ViewerRig(farPlane: 1500)

    private let context: ExperienceContext
    private var flight = SpaceFlight()
    private var planets: [SCNNode] = []
    private let environment = SceneAssets.model("SpaceEnvironment")
    private let stars: SCNNode
    private let hud = TextPanel(width: 1.5, height: 0.4, fontSize: 66)
    private var notice: String?
    private var noticeTime: Float = 0

    init(context: ExperienceContext) {
        self.context = context
        stars = Self.makeStars(count: 1400, radius: 900)
        scene.rootNode.addChildNode(stars)

        for planet in SpaceFlight.planets {
            let sphere = SCNSphere(radius: CGFloat(planet.radius))
            sphere.segmentCount = 56
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = SceneAssets.image(planet.texture, "png")
            material.roughness.contents = 0.85
            // Luz própria fraca: o lado noturno continua visível.
            material.emission.contents = SceneAssets.image(planet.texture, "png")
            material.emission.intensity = 0.12
            sphere.materials = [material]
            let node = SCNNode(geometry: sphere)
            node.simdPosition = planet.position
            scene.rootNode.addChildNode(node)
            planets.append(node)
        }

        environment.simdPosition = SIMD3(-22, -4, -48)
        environment.simdEulerAngles = SIMD3(0.35, 0, 0.2)
        scene.rootNode.addChildNode(environment)
        scatterAsteroids()

        scene.rootNode.addChildNode(rig.body)
        hud.node.simdPosition = SIMD3(0, -0.72, -1.9)
        hud.node.simdEulerAngles = SIMD3(-0.35, 0, 0)
        rig.body.addChildNode(hud.node)
        refresh()
    }

    func update(_ frame: FrameContext) {
        if frame.isSelected {
            flight.toggleCruise()
            context.play(.select)
        }
        var throttle = frame.input.strongestStick.y
        throttle = max(throttle, frame.input.right.trigger, frame.isHolding ? 1 : 0)
        if let planet = flight.update(elapsed: frame.elapsed, direction: rig.gaze, throttle: throttle) {
            notice = "\(planet.name) descoberto\n\(planet.fact)"
            noticeTime = 6
            context.play(.discover)
            context.library.recordScore(flight.discovered.count, for: .space)
        }
        noticeTime -= frame.elapsed
        if noticeTime <= 0 { notice = nil }

        for (index, node) in planets.enumerated() {
            node.simdEulerAngles.y += frame.elapsed * (0.03 + 0.01 * Float(index))
        }
        environment.simdEulerAngles.y += frame.elapsed * 0.04
        refresh()
    }

    private func refresh() {
        rig.body.simdPosition = flight.position
        // As estrelas acompanham a nave e parecem infinitamente distantes.
        stars.simdPosition = flight.position
        hud.show(notice ?? status)
    }

    private var status: String {
        let speed = Int(flight.speed.rounded())
        guard let next = flight.nearestUndiscovered else {
            return "Todos os planetas descobertos\n\(speed) m/s"
        }
        let distance = Int(max(simd_distance(next.position, flight.position) - next.radius, 0))
        let found = "\(flight.discovered.count)/\(SpaceFlight.planets.count)"
        return "\(found) planetas  \(speed) m/s\nMais próximo: \(next.name), \(distance) m"
    }

    private func scatterAsteroids() {
        var generator = SeededGenerator(seed: 5)
        for index in 0..<36 {
            let rock = SceneAssets.part("Asteroid\(index % 6)", of: "SpaceEnvironment")
            let angle = Float.random(in: 0...(2 * .pi), using: &generator)
            let distance = Float.random(in: 55...85, using: &generator)
            rock.simdPosition = SIMD3(
                cos(angle) * distance, Float.random(in: -9...9, using: &generator), sin(angle) * distance
            )
            rock.simdScale = SIMD3(repeating: Float.random(in: 0.5...2.4, using: &generator))
            rock.simdEulerAngles = SIMD3(angle, distance, 0)
            scene.rootNode.addChildNode(rock)
        }
    }

    /// Todas as estrelas em uma única geometria de pontos: uma chamada de desenho.
    private static func makeStars(count: Int, radius: Float) -> SCNNode {
        var generator = SeededGenerator(seed: 77)
        var vertices: [SCNVector3] = []
        for _ in 0..<count {
            let y = Float.random(in: -1...1, using: &generator)
            let angle = Float.random(in: 0...(2 * .pi), using: &generator)
            let ring = (1 - y * y).squareRoot()
            vertices.append(SCNVector3(cos(angle) * ring * radius, y * radius, sin(angle) * ring * radius))
        }
        let source = SCNGeometrySource(vertices: vertices)
        let element = SCNGeometryElement(indices: Array(0..<Int32(count)), primitiveType: .point)
        element.pointSize = 3
        element.minimumPointScreenSpaceRadius = 0.8
        element.maximumPointScreenSpaceRadius = 2.2
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.85, green: 0.93, blue: 1, alpha: 1)
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
}
