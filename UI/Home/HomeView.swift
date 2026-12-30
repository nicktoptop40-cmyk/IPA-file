import SwiftUI

struct HomeView: View {
    var body: some View {
        SectionScreen(title: "VR BOX OS", subtitle: "Neon White Ultimate") {
            HeroPanel()
            AppsRow()
            GamesRow()
            FeatureTiles()
        }
    }
}

private struct SectionTitle: View {
    @Environment(AppRouter.self) private var router
    let title: String
    let section: AppSection

    var body: some View {
        HStack {
            Text(title)
                .font(NeonTheme.display(.title3))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Ver tudo") { router.open(section) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NeonTheme.cyanDeep)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
    }
}

/// Entrada principal: os controles do app e o botão que abre o modo VR.
private struct HeroPanel: View {
    @Environment(AppRouter.self) private var router
    @Environment(SettingsStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.renderProfile) private var profile
    @State private var isRaised = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let art = SceneAssets.image("hero", "png") {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .shadow(color: NeonTheme.violet.opacity(0.55 * profile.glow), radius: 26, y: 18)
                    .offset(y: isRaised ? -7 : 5)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Suas mãos viram controles")
                    .font(NeonTheme.display(.title2))
                Text("Aponte e faça uma pinça para clicar.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
            }
            Button {
                router.launch(.home, stereo: true)
            } label: {
                Label("Entrar em VR", systemImage: "eyeglasses")
                    .font(.headline)
                    .foregroundStyle(NeonTheme.ink)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(.white, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            Button {
                router.open(.vr)
            } label: {
                Label("Headset: \(store.settings.headset.name)", systemImage: "chevron.right")
                    .labelStyle(TrailingIconLabelStyle())
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.09, green: 0.12, blue: 0.34), Color(red: 0.22, green: 0.12, blue: 0.50)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .overlay {
                    RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(NeonTheme.hologram, lineWidth: 1.5)
                }
                .shadow(color: NeonTheme.violet.opacity(0.35 * profile.glow), radius: 24, y: 14)
        }
        .padding(.horizontal, 20)
        .onAppear {
            guard !reduceMotion, profile.isAnimated else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { isRaised = true }
        }
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

private struct AppsRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(spacing: 4) {
            SectionTitle(title: "Apps em janelas", section: .library)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(library.shortcuts.filter { $0.webURL != nil }) { shortcut in
                        Button {
                            if let url = shortcut.webURL { router.launch(.apps, stereo: true, url: url) }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: shortcut.symbolName)
                                    .font(.system(size: 26, weight: .medium))
                                    .foregroundStyle(NeonTheme.hologram)
                                    .frame(width: 68, height: 68)
                                    .glassPanel(radius: 22)
                                Text(shortcut.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .frame(width: 80)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

private struct GamesRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tilt: Double = reduceMotion ? 0 : 24
        VStack(spacing: 4) {
            SectionTitle(title: "Jogos", section: .games)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(ExperienceKind.allCases.filter { $0.category != nil }) { game in
                        Button {
                            router.launch(game, stereo: true)
                        } label: {
                            cover(game)
                        }
                        .buttonStyle(.plain)
                        .scrollTransition(.interactive, axis: .horizontal) { card, phase in
                            card
                                .rotation3DEffect(.degrees(phase.value * -tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                                .opacity(1 - abs(phase.value) * 0.3)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(height: 158)
        }
    }

    private func cover(_ game: ExperienceKind) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let image = SceneAssets.image(game.coverName, "jpg") {
                Image(uiImage: image).resizable().scaledToFill()
            }
            LinearGradient(colors: [.clear, NeonTheme.ink.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            Text(game.title)
                .font(NeonTheme.display(.headline))
                .foregroundStyle(.white)
                .padding(14)
        }
        .frame(width: 244, height: 152)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(game.title)
        .accessibilityAddTraits(.isButton)
    }
}

private struct FeatureTiles: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: 14) {
            ForEach([AppSection.roblox, .controllers]) { section in
                Button {
                    router.open(section)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: section.symbolName)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(NeonTheme.hologram)
                            .frame(height: 34)
                        Text(section.title).font(NeonTheme.display(.headline))
                        Text(section.summary)
                            .font(.footnote)
                            .foregroundStyle(NeonTheme.inkSoft)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPanel()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
    }
}
