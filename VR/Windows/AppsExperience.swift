import SceneKit

/// Área de trabalho VR: sites em janelas flutuantes, movidas com pinça.
@MainActor
final class AppsExperience: Experience {
    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    let windows: WindowSystem
    private(set) var wantsToExit = false
    private let context: ExperienceContext

    init(context: ExperienceContext) {
        self.context = context
        windows = WindowSystem(shortcuts: context.library.shortcuts, initialURL: context.initialURL)
        scene.rootNode.addChildNode(SceneAssets.model("HomeEnvironment"))
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        windows.onRecenter = { [weak self] in self?.context.services.tracker.recenter() }
        windows.onExit = { [weak self] in self?.wantsToExit = true }
    }

    func update(_ frame: FrameContext) {
        windows.update(
            pointers: frame.pointers, scroll: frame.input.strongestStick.y, elapsed: frame.elapsed,
            dwell: Float(context.store.settings.gazeDwell)
        )
        if windows.didActivate { context.play(.select) }
    }

    func stop() {
        windows.closeAll()
    }
}
