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

/// Atalho para outro app por URL Scheme público. O iOS abre o app em tela cheia, fora do VR BOX OS.
struct AppShortcut: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var address: String
    var symbolName: String
    var category: AppCategory

    var url: URL? { URL(string: address) }

    static let catalog = [
        AppShortcut(id: "youtube", name: "YouTube", address: "youtube://", symbolName: "play.rectangle", category: .media),
        AppShortcut(id: "spotify", name: "Spotify", address: "spotify://", symbolName: "music.note.list", category: .media),
        AppShortcut(id: "netflix", name: "Netflix", address: "nflx://", symbolName: "film", category: .media),
        AppShortcut(id: "music", name: "Música", address: "music://", symbolName: "music.note", category: .media),
        AppShortcut(id: "whatsapp", name: "WhatsApp", address: "whatsapp://", symbolName: "message", category: .social),
        AppShortcut(id: "instagram", name: "Instagram", address: "instagram://", symbolName: "camera", category: .social),
        AppShortcut(id: "telegram", name: "Telegram", address: "tg://", symbolName: "paperplane", category: .social),
        AppShortcut(id: "sms", name: "Mensagens", address: "sms:", symbolName: "bubble.left", category: .social),
        AppShortcut(id: "maps", name: "Mapas", address: "maps://", symbolName: "map", category: .tools),
        AppShortcut(id: "web", name: "Navegador", address: "https://www.google.com", symbolName: "safari", category: .tools)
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
