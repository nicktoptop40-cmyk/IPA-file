import SceneKit

/// Cinema: vídeo ou imagem 2D em uma tela grande. Arquivos lado a lado (SBS) ganham profundidade no Modo VR.
@MainActor
final class CinemaExperience: Experience {
    let scene = SkyStyle.night.makeScene()
    let rig = ViewerRig(farPlane: 160)

    private static let maximumSize = SIMD2<Double>(5.6, 3.15)
    private let context: ExperienceContext
    private let leftScreen = SCNNode(geometry: SCNPlane(width: 5.6, height: 3.15))
    private let rightScreen = SCNNode(geometry: SCNPlane(width: 5.6, height: 3.15))
    private let hint = TextPanel(width: 2.6, height: 0.5, fontSize: 58)
    private var video: VideoSource?
    private var aspect = 16.0 / 9.0
    private(set) var isSideBySide = false

    init(context: ExperienceContext) {
        self.context = context
        let room = SceneAssets.model("HomeEnvironment")
        room.opacity = 1
        scene.rootNode.addChildNode(room)
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0.6)
        for (screen, mask) in [(leftScreen, ViewerRig.leftOnly), (rightScreen, ViewerRig.rightOnly)] {
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = SceneAssets.image("cover_cinema", "jpg")
            screen.geometry?.materials = [material]
            screen.categoryBitMask = mask
            screen.simdPosition = SIMD3(0, 2.25, -3.9)
            scene.rootNode.addChildNode(screen)
        }
        hint.node.simdPosition = SIMD3(0, 0.42, -3.2)
        hint.node.simdEulerAngles = SIMD3(-0.35, 0, 0)
        scene.rootNode.addChildNode(hint.node)
        hint.show("Escolha um vídeo ou uma imagem\nToque para pausar ou continuar")
    }

    func update(_ frame: FrameContext) {
        guard let video else { return }
        if frame.isSelected {
            video.togglePlayback()
            hint.show(video.isPlaying ? "" : "Pausado\nToque para continuar")
        }
        if let texture = video.nextTexture() { show(texture) }
        if let value = video.aspect, abs(value - aspect) > 0.01 {
            aspect = value
            layout()
        }
    }

    func open(url: URL) {
        video?.stop()
        video = nil
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        if let image = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(UIImage.init(data:)) {
            aspect = image.size.width / max(image.size.height, 1)
            show(image)
        } else {
            video = VideoSource(url: url, volume: context.store.settings.volume)
        }
        hint.show("")
        layout()
    }

    func setSideBySide(_ isOn: Bool) {
        isSideBySide = isOn
        layout()
    }

    func stop() {
        video?.stop()
        video = nil
    }

    private func show(_ contents: Any) {
        for screen in [leftScreen, rightScreen] {
            screen.geometry?.firstMaterial?.diffuse.contents = contents
        }
    }

    /// Em SBS cada olho vê metade da imagem.
    private func layout() {
        let visible = max(isSideBySide ? aspect / 2 : aspect, 0.1)
        let width = min(Self.maximumSize.x, Self.maximumSize.y * visible)
        for (index, screen) in [leftScreen, rightScreen].enumerated() {
            if let plane = screen.geometry as? SCNPlane {
                plane.width = width
                plane.height = width / visible
            }
            var transform = SCNMatrix4MakeScale(isSideBySide ? 0.5 : 1, 1, 1)
            if isSideBySide, index == 1 { transform.m41 = 0.5 }
            screen.geometry?.firstMaterial?.diffuse.contentsTransform = transform
        }
    }
}
