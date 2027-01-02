import Foundation

/// Argumentos de linha de comando usados pelo CI para abrir uma tela específica.
/// Exemplo: `simctl launch <id> <bundle> -tela games` ou `-experiencia runner -estereo YES`.
enum LaunchOptions {
    /// Mostra mãos de exemplo no lugar da câmera.
    @MainActor private(set) static var showsDemoHands = false
    /// Abertura parada neste instante, para as capturas.
    @MainActor private(set) static var introTime: Float?
    /// Página dos Ajustes em VR aberta ao entrar.
    @MainActor private(set) static var settingsPage: String?

    @MainActor
    static func apply(to router: AppRouter, store: SettingsStore) {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let section = defaults.string(forKey: "tela").flatMap(AppSection.init(rawValue:)) {
            router.open(section)
        }
        if let host = defaults.string(forKey: "pc"), let code = defaults.string(forKey: "codigo") {
            store.settings.pcHost = host
            store.settings.pcCode = code
        }
        if let kind = defaults.string(forKey: "experiencia").flatMap(ExperienceKind.init(rawValue:)) {
            // As capturas começam sempre do mesmo ponto, sem a calibração da primeira vez.
            store.settings.hasCalibratedHands = true
            store.settings.environment = defaults.string(forKey: "ambiente").flatMap(EnvironmentKind.init(rawValue:)) ?? .oasis
            store.settings.handStyle = defaults.string(forKey: "estilo").flatMap(HandStyle.init(rawValue:)) ?? .controllers
            showsDemoHands = defaults.bool(forKey: "maos")
            introTime = defaults.object(forKey: "abertura") == nil ? nil : defaults.float(forKey: "abertura")
            store.settings.showsIntro = introTime != nil
            settingsPage = defaults.string(forKey: "ajustes")
            let url = defaults.string(forKey: "site").flatMap(URL.init(string:))
            router.launch(kind, stereo: defaults.bool(forKey: "estereo"), url: url)
        }
        #endif
    }
}
