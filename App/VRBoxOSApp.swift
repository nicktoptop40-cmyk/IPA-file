import SwiftUI

@main
struct VRBoxOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var services = AppServices()
    @State private var settings = SettingsStore()
    @State private var library = LibraryStore()
    @State private var router = AppRouter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
                .environment(settings)
                .environment(library)
                .environment(router)
                .tint(NeonTheme.cyanDeep)
                .preferredColorScheme(.light)
                .task {
                    services.start()
                    LaunchOptions.apply(to: router, store: settings)
                }
        }
    }
}
