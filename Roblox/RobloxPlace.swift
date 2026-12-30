import Foundation

/// Uma experiência do Roblox, identificada pelo Place ID.
struct RobloxPlace: Codable, Identifiable, Equatable {
    var id: Int
    var name: String

    /// Place IDs conferidos na API pública do Roblox em dezembro de 2026.
    static let popular = [
        RobloxPlace(id: 4_924_922_222, name: "Brookhaven RP"), RobloxPlace(id: 2_753_915_549, name: "Blox Fruits"),
        RobloxPlace(id: 920_587_237, name: "Adopt Me!"), RobloxPlace(id: 1_962_086_868, name: "Tower of Hell"),
        RobloxPlace(id: 142_823_291, name: "Murder Mystery 2"), RobloxPlace(id: 606_849_621, name: "Jailbreak")
    ]

    static let appURL = URL(string: "roblox://")!
    static let storeURL = URL(string: "https://apps.apple.com/app/id431946152")!
    static let siteURL = URL(string: "https://www.roblox.com/charts")!

    /// Link direto documentado pelo Roblox: abre a experiência no app instalado.
    var launchURL: URL? { URL(string: "roblox://placeId=\(id)") }

    /// Lê o Place ID de um link do Roblox ou de um número.
    static func placeID(from text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = Int(value) { return id > 0 ? id : nil }
        guard let link = URLComponents(string: value), let host = link.host?.lowercased(),
              host == "roblox.com" || host.hasSuffix(".roblox.com") else { return nil }
        if let item = link.queryItems?.first(where: { $0.name.lowercased() == "placeid" }), let id = item.value.flatMap(Int.init) {
            return id
        }
        let parts = link.path.split(separator: "/")
        guard let index = parts.firstIndex(of: "games"), parts.indices.contains(index + 1) else { return nil }
        return Int(parts[index + 1])
    }
}

/// Nomes e ícones pela API pública do Roblox, sem conta.
enum RobloxAPI {
    private struct Icons: Decodable {
        struct Item: Decodable {
            var targetId: Int
            var imageUrl: String?
        }
        var data: [Item]
    }

    private struct Universe: Decodable { var universeId: Int? }
    private struct Games: Decodable {
        struct Item: Decodable { var name: String }
        var data: [Item]
    }

    static func icons(for ids: [Int]) async -> [Int: URL] {
        guard !ids.isEmpty else { return [:] }
        let list = ids.map(String.init).joined(separator: ",")
        let address = "https://thumbnails.roblox.com/v1/places/gameicons?placeIds=\(list)&size=256x256&format=Png"
        guard let result: Icons = await fetch(address) else { return [:] }
        let pairs = result.data.compactMap { item in item.imageUrl.flatMap(URL.init(string:)).map { (item.targetId, $0) } }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    static func name(of id: Int) async -> String? {
        guard let universe: Universe = await fetch("https://apis.roblox.com/universes/v1/places/\(id)/universe"),
              let universeID = universe.universeId,
              let games: Games = await fetch("https://games.roblox.com/v1/games?universeIds=\(universeID)") else { return nil }
        return games.data.first?.name
    }

    private static func fetch<T: Decodable>(_ address: String) async -> T? {
        guard let url = URL(string: address), let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
