import SwiftUI

struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let profile = RenderProfile.resolve(
            settings: store.settings,
            isLowPowerMode: services.battery.reading.isLowPowerMode,
            reduceMotion: reduceMotion,
            maximumFPS: services.capabilities.maximumFPS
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
        case .settings: SettingsView()
        }
    }
}

#Preview {
    RootView()
        .environment(AppServices())
        .environment(SettingsStore())
        .environment(AppRouter())
}
