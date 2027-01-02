import SceneKit

/// Área de trabalho VR: sites em janelas flutuantes, movidas com pinça.
@MainActor
final class AppsExperience: Experience {
    let scene = SkyStyle.white.makeScene()
    let rig = ViewerRig(farPlane: 160)
    let windows: WindowSystem
    private(set) var nextKind: ExperienceKind?
    private(set) lazy var stage: EnvironmentStage? = EnvironmentStage(scene: scene)
    private(set) var wantsToExit = false
    private let context: ExperienceContext
    private var statusTimer: Float = 1

    init(context: ExperienceContext) {
        self.context = context
        windows = WindowSystem(shortcuts: context.library.shortcuts, initialURL: context.initialURL)
        windows.store = context.store
        stage?.apply(context.store.settings.environment)
        scene.rootNode.addChildNode(rig.body)
        rig.body.simdPosition = SIMD3(0, 1.6, 0)
        windows.onRecenter = { [weak self] in self?.context.services.tracker.recenter() }
        windows.onExit = { [weak self] in self?.wantsToExit = true }
        windows.onExperience = { [weak self] in self?.nextKind = $0 }
        windows.onEnvironment = { [weak self] in self?.changeEnvironment() }
        windows.onPassthrough = { [weak self] in self?.togglePassthrough() }
        #if DEBUG
        if let page = LaunchOptions.settingsPage.flatMap(SettingsPanel.Page.init(rawValue:)) { windows.toggleSettings(page: page) }
        #endif
    }

    func update(_ frame: FrameContext) {
        windows.update(
            pointers: frame.pointers, scroll: frame.input.strongestStick.y, elapsed: frame.elapsed,
            dwell: Float(context.store.settings.gazeDwell), head: frame.pose
        )
        if frame.hands.swipe != 0 { windows.turnLauncherPage(by: -frame.hands.swipe) }
        if frame.hands.opensMenu {
            windows.toggleLauncher(yaw: HeadMath.angles(of: frame.pose.orientation).yaw)
            context.play(.discover)
        }
        showStatus(elapsed: frame.elapsed)
        if windows.didActivate { context.play(.select) }
    }

    private func changeEnvironment() {
        context.store.settings.environment = EnvironmentStage.next(after: context.store.settings.environment)
    }

    private func togglePassthrough() {
        let isOn = context.store.settings.environment == .passthrough
        context.store.settings.environment = isOn ? .oasis : .passthrough
    }

    private func showStatus(elapsed: Float) {
        statusTimer += elapsed
        guard statusTimer >= 0.5 else { return }
        statusTimer = 0
        let services = context.services
        windows.showStatus(
            time: ClockFormatter.time(.now, uses24Hour: context.store.settings.uses24HourClock),
            battery: services.battery.reading.label, quality: services.hands.quality
        )
    }

    func stop() {
        windows.closeAll()
    }
}
