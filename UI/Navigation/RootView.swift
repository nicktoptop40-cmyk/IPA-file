import SwiftUI

struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var router = router
        let profile = RenderProfile.resolve(
            settings: store.settings,
            isLowPowerMode: services.battery.reading.isLowPowerMode,
            reduceMotion: reduceMotion,
            maximumFPS: services.capabilities.maximumFPS,
            thermalState: services.battery.thermalState
        )
        ZStack {
            HoloBackground()
            screen
                .id(router.section)
                .transition(.opacity)
            VStack {
                Spacer()
                NavigationDock()
            }
            .padding(.bottom, 8)
            FloatingSystemBar()
        }
        .animation(profile.isAnimated ? .snappy(duration: 0.3) : nil, value: router.section)
        .fullScreenCover(item: $router.launched) { launch in
            ExperienceView(launch: launch)
                .environment(\.renderProfile, profile)
        }
        .environment(\.renderProfile, profile)
        .foregroundStyle(NeonTheme.ink)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: router.section) { _, _ in
            store.settings.hapticsEnabled ? .selection : nil
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch router.section {
        case .home: HomeView()
        case .library: LibraryView()
        case .games: GamesView()
        case .vr: VRModeView()
        case .roblox: RobloxView()
        case .controllers: ControllersView()
        case .settings: SettingsView()
        }
    }
}

#Preview {
    RootView()
        .environment(AppServices())
        .environment(SettingsStore())
        .environment(LibraryStore())
        .environment(AppRouter())
}
