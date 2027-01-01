import Foundation

enum AppCategory: String, Codable, CaseIterable, Identifiable {
    case media, social, tools, custom

    var id: Self { self }

    var label: String {
        switch self {
        case .media: "Mídia"
        case .social: "Conversas"
        case .tools: "Ferramentas"
        case .custom: "Meus atalhos"
        }
    }
}

/// Serviço que abre como site em uma janela do VR BOX OS, como app instalado no iPhone, ou dos dois jeitos.
struct AppShortcut: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    /// URL Scheme do app instalado, ou o endereço do site.
    var address: String
    /// Versão web, para as janelas da cena.
    var web: String?
    var symbolName: String
    var category: AppCategory

    var url: URL? { URL(string: address) }

    var webURL: URL? {
        if let web { return URL(string: web) }
        return address.hasPrefix("http") ? url : nil
    }

    /// O Roblox não abre como janela: vai direto para o jogo em tela cheia.
    var experience: ExperienceKind? { id == "roblox" ? .pc : nil }

    static let catalog = [
        AppShortcut(id: "google", name: "Google", address: "https://www.google.com", symbolName: "magnifyingglass", category: .tools),
        AppShortcut(id: "youtube", name: "YouTube", address: "youtube://", web: "https://m.youtube.com", symbolName: "play.rectangle.fill", category: .media),
        AppShortcut(id: "maps", name: "Mapas", address: "maps://", web: "https://www.google.com/maps", symbolName: "map.fill", category: .tools),
        AppShortcut(id: "wikipedia", name: "Wikipédia", address: "https://pt.m.wikipedia.org", symbolName: "book.fill", category: .tools),
        AppShortcut(id: "twitch", name: "Twitch", address: "twitch://", web: "https://m.twitch.tv", symbolName: "dot.radiowaves.left.and.right", category: .media),
        AppShortcut(id: "instagram", name: "Instagram", address: "instagram://", web: "https://www.instagram.com", symbolName: "camera.fill", category: .social),
        AppShortcut(id: "telegram", name: "Telegram", address: "tg://", web: "https://web.telegram.org", symbolName: "paperplane.fill", category: .social),
        AppShortcut(id: "roblox", name: "Roblox", address: "roblox://", web: "https://www.roblox.com/charts", symbolName: "cube.fill", category: .media),
        AppShortcut(id: "spotify", name: "Spotify", address: "spotify://", symbolName: "music.note.list", category: .media),
        AppShortcut(id: "netflix", name: "Netflix", address: "nflx://", symbolName: "film", category: .media),
        AppShortcut(id: "music", name: "Música", address: "music://", symbolName: "music.note", category: .media),
        AppShortcut(id: "whatsapp", name: "WhatsApp", address: "whatsapp://", symbolName: "message.fill", category: .social),
        AppShortcut(id: "sms", name: "Mensagens", address: "sms:", symbolName: "bubble.left.fill", category: .social)
    ]

    /// Aceita `esquema://...` ou um endereço de site. Devolve nil se não for um endereço que o iOS possa abrir.
    static func custom(name: String, address: String) -> AppShortcut? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains(":") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        if scheme.hasPrefix("http"), url.host()?.contains(".") != true { return nil }
        return AppShortcut(
            id: "custom." + UUID().uuidString, name: title, address: text, symbolName: "link", category: .custom
        )
    }
}
