import SwiftUI

struct GamesView: View {
    @Environment(LibraryStore.self) private var library
    @State private var category: GameCategory?

    var body: some View {
        SectionScreen(title: "Jogos", subtitle: "Feitos para o VR BOX OS, na tela ou no headset") {
            FilterChips(values: GameCategory.allCases, label: \.label, selection: $category)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                ForEach(games) { game in
                    GameCard(game: game)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var games: [ExperienceKind] {
        ExperienceKind.allCases
            .filter { $0.category != nil && (category == nil || $0.category == category) }
            .sorted { rank($0) > rank($1) }
    }

    private func rank(_ game: ExperienceKind) -> Int {
        library.isFavorite(LibraryStore.key(for: game)) ? 1 : 0
    }
}

private struct GameCard: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    let game: ExperienceKind

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let cover = SceneAssets.image(game.coverName, "jpg") {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipped()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(game.title)
                        .font(NeonTheme.display(.title3))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    FavoriteButton(key: LibraryStore.key(for: game), name: game.title)
                }
                Text(game.summary)
                    .font(.subheadline)
                    .foregroundStyle(NeonTheme.inkSoft)
                if let record {
                    Text(record)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(NeonTheme.cyanDeep)
                }
                HStack(spacing: 10) {
                    PrimaryButton(title: "Abrir", symbolName: "play.fill") {
                        router.launch(game, stereo: false)
                    }
                    SecondaryButton(title: "No headset", symbolName: "eyeglasses") {
                        router.launch(game, stereo: true)
                    }
                }
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: NeonTheme.panelRadius, style: .continuous))
        .glassPanel()
    }

    private var record: String? {
        let best = library.bestScore(for: game)
        guard best > 0 else { return nil }
        switch game {
        case .space: return "\(best) de \(SpaceFlight.planets.count) planetas descobertos"
        case .arena: return "Melhor precisão: \(best) pontos"
        default: return "Recorde: \(best) pontos"
        }
    }
}
