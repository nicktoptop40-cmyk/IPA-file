import SwiftUI

/// Modo Roblox: abre experiências direto no app oficial, que precisa estar instalado.
struct RobloxView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @Environment(SettingsStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var isInstalled = false
    @State private var icons: [Int: URL] = [:]
    @State private var isAdding = false
    @State private var hasFailed = false
    @State private var chosen: RobloxPlace?

    var body: some View {
        SectionScreen(title: "Roblox", subtitle: "Em VR pelo seu PC, ou no app do iPhone") {
            PCPanel()
            status
            HStack {
                Text("Experiências").font(NeonTheme.display(.title3))
                Spacer()
                Button("Adicionar experiência", systemImage: "plus") { isAdding = true }
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal, 20)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                ForEach(library.robloxPlaces) { place in
                    PlaceCard(place: place, icon: icons[place.id], isEnabled: isInstalled || hasPC) { choose(place) }
                }
            }
            .padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 12) {
                Text("Como funciona").font(.headline)
                Label("Pelo PC: o Roblox roda no computador, em VR, e a imagem vem para o headset. O som sai no PC.", systemImage: "desktopcomputer")
                Label("Pelo iPhone: abre em tela cheia no app do Roblox, fora do headset.", systemImage: "iphone")
                Label(
                    services.controllers.names.first.map { "\($0) conectado: também funciona no Roblox." }
                        ?? "Um controle Bluetooth pareado no iPhone também funciona no Roblox.",
                    systemImage: "gamecontroller"
                )
            }
            .font(.subheadline)
            .panelPadding()
        }
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .task(id: library.robloxPlaces.map(\.id)) { icons = await RobloxAPI.icons(for: library.robloxPlaces.map(\.id)) }
        .sheet(isPresented: $isAdding) { NewPlaceView() }
        .confirmationDialog(chosen?.name ?? "", isPresented: isChoosing, titleVisibility: .visible, presenting: chosen) { place in
            Button("Jogar em VR pelo PC") { router.launch(.pc, stereo: true, url: place.launchURL) }
            Button("Abrir no iPhone") { launch(place) }
        }
        .alert("O Roblox não abriu", isPresented: $hasFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Confira se o app está instalado e atualizado.")
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(isInstalled ? "Roblox instalado" : "Roblox não encontrado",
                  systemImage: isInstalled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(NeonTheme.display(.title3))
                .foregroundStyle(isInstalled ? NeonTheme.cyanDeep : NeonTheme.violet)
            if isInstalled {
                HStack(spacing: 10) {
                    PrimaryButton(title: "Abrir Roblox", symbolName: "play.fill") { openURL(RobloxPlace.appURL) }
                    SecondaryButton(title: "Escolher em VR", symbolName: "eyeglasses") {
                        router.launch(.apps, stereo: true, url: RobloxPlace.siteURL)
                    }
                }
            } else {
                Text("Este modo precisa do app do Roblox neste iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(NeonTheme.inkSoft)
                PrimaryButton(title: "Baixar na App Store", symbolName: "arrow.down.circle") { openURL(RobloxPlace.storeURL) }
            }
        }
        .panelPadding()
    }

    private func refresh() {
        isInstalled = UIApplication.shared.canOpenURL(RobloxPlace.appURL)
    }

    private var hasPC: Bool { store.settings.hasPC }

    private var isChoosing: Binding<Bool> {
        Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } })
    }

    private func choose(_ place: RobloxPlace) {
        if hasPC, isInstalled {
            chosen = place
        } else if hasPC {
            router.launch(.pc, stereo: true, url: place.launchURL)
        } else {
            launch(place)
        }
    }

    private func launch(_ place: RobloxPlace) {
        guard let url = place.launchURL else { return }
        openURL(url) { accepted in hasFailed = !accepted }
    }
}

private struct PlaceCard: View {
    @Environment(LibraryStore.self) private var library
    let place: RobloxPlace
    let icon: URL?
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                AsyncImage(url: icon) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack {
                        NeonTheme.ink
                        Image(systemName: "cube.fill")
                            .font(.largeTitle)
                            .foregroundStyle(NeonTheme.hologram)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(place.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(10)
            .glassPanel(radius: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
        .contextMenu {
            Button("Remover", systemImage: "trash", role: .destructive) { library.removeRobloxPlace(place) }
        }
    }
}

private struct NewPlaceView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSaving = false

    var body: some View {
        let id = RobloxPlace.placeID(from: text)
        NavigationStack {
            Form {
                Section {
                    TextField("Link da experiência", text: $text, prompt: Text("https://www.roblox.com/games/..."))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text("No Roblox, toque em Compartilhar na página do jogo e cole o link aqui. O número do jogo também serve.")
                }
            }
            .navigationTitle("Nova experiência")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        guard let id else { return }
                        isSaving = true
                        Task {
                            library.addRobloxPlace(RobloxPlace(id: id, name: await RobloxAPI.name(of: id) ?? "Experiência \(id)"))
                            dismiss()
                        }
                    }
                    .disabled(id == nil || isSaving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
