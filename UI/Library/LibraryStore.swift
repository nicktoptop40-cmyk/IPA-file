import Foundation
import Observation

struct HistoryEntry: Codable, Equatable, Identifiable {
    var id: String
    var date: Date
}

struct LibraryData: Codable, Equatable {
    var favorites: Set<String> = []
    var history: [HistoryEntry] = []
    var customShortcuts: [AppShortcut] = []
    var bestScores: [String: Int] = [:]
    /// Nil até o usuário mudar a lista inicial.
    var robloxPlaces: [RobloxPlace]?
}

/// Favoritos, histórico, atalhos próprios e recordes, gravados em UserDefaults.
@MainActor
@Observable
final class LibraryStore {
    static let storageKey = "vrboxos.library.v1"
    private static let historyLimit = 30

    private(set) var data: LibraryData {
        didSet {
            if data != oldValue { save() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
        data = stored.flatMap { try? JSONDecoder().decode(LibraryData.self, from: $0) } ?? LibraryData()
    }

    var shortcuts: [AppShortcut] { data.customShortcuts + AppShortcut.catalog }

    static func key(for shortcut: AppShortcut) -> String { "app." + shortcut.id }
    static func key(for game: ExperienceKind) -> String { "game." + game.rawValue }

    func isFavorite(_ key: String) -> Bool { data.favorites.contains(key) }

    func toggleFavorite(_ key: String) {
        if data.favorites.remove(key) == nil { data.favorites.insert(key) }
    }

    func recordApp(_ shortcut: AppShortcut) { record(Self.key(for: shortcut)) }
    func recordGame(_ game: ExperienceKind) { record(Self.key(for: game)) }

    func lastUse(of key: String) -> Date? {
        data.history.first { $0.id == key }?.date
    }

    func clearHistory() { data.history = [] }

    func add(_ shortcut: AppShortcut) { data.customShortcuts.insert(shortcut, at: 0) }

    func remove(_ shortcut: AppShortcut) {
        var copy = data
        copy.customShortcuts.removeAll { $0.id == shortcut.id }
        copy.favorites.remove(Self.key(for: shortcut))
        copy.history.removeAll { $0.id == Self.key(for: shortcut) }
        data = copy
    }

    var robloxPlaces: [RobloxPlace] { data.robloxPlaces ?? RobloxPlace.popular }

    func addRobloxPlace(_ place: RobloxPlace) {
        data.robloxPlaces = [place] + robloxPlaces.filter { $0.id != place.id }
    }

    func removeRobloxPlace(_ place: RobloxPlace) {
        data.robloxPlaces = robloxPlaces.filter { $0.id != place.id }
    }

    func bestScore(for game: ExperienceKind) -> Int { data.bestScores[game.rawValue] ?? 0 }

    func recordScore(_ score: Int, for game: ExperienceKind) {
        if score > bestScore(for: game) { data.bestScores[game.rawValue] = score }
    }

    /// Mantém uma entrada por item, com a mais recente primeiro.
    private func record(_ key: String) {
        var history = data.history.filter { $0.id != key }
        history.insert(HistoryEntry(id: key, date: .now), at: 0)
        data.history = Array(history.prefix(Self.historyLimit))
    }

    private func save() {
        guard let encoded = try? JSONEncoder().encode(data) else { return }
        defaults.set(encoded, forKey: Self.storageKey)
    }
}
