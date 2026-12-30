import Foundation

/// Argumentos de linha de comando usados pelo CI para abrir uma tela específica.
/// Exemplo: `simctl launch <id> <bundle> -tela games` ou `-experiencia runner -estereo YES`.
enum LaunchOptions {
    @MainActor
    static func apply(to router: AppRouter) {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let section = defaults.string(forKey: "tela").flatMap(AppSection.init(rawValue:)) {
            router.open(section)
        }
        if let kind = defaults.string(forKey: "experiencia").flatMap(ExperienceKind.init(rawValue:)) {
            let url = defaults.string(forKey: "site").flatMap(URL.init(string:))
            router.launch(kind, stereo: defaults.bool(forKey: "estereo"), url: url)
        }
        #endif
    }
}
