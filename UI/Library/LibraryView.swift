import SwiftUI

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @State private var query = ""
    @State private var category: AppCategory?
    @State private var isAdding = false

    var body: some View {
        SectionScreen(title: "Apps", subtitle: "Sites em janelas no VR e atalhos para o iPhone") {
            HStack(spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(NeonTheme.inkSoft)
                        .accessibilityHidden(true)
                    TextField("Pesquisar", text: $query)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .glassPanel(radius: 24)
                Button("Novo atalho", systemImage: "plus") { isAdding = true }
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .frame(width: 48, height: 48)
                    .glassPanel(radius: 24)
            }
            .padding(.horizontal, 20)

            FilterChips(values: AppCategory.allCases, label: \.label, selection: $category)

            let results = matches
            if results.isEmpty {
                Text(category == .custom && query.isEmpty
                    ? "Toque em + para criar um atalho com o endereço de um app ou site."
                    : "Nenhum atalho encontrado.")
                    .font(.subheadline)
                    .foregroundStyle(NeonTheme.inkSoft)
                    .padding(.horizontal, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(results) { shortcut in
                        ShortcutRow(shortcut: shortcut)
                        if shortcut.id != results.last?.id { Divider().padding(.leading, 72) }
                    }
                }
                .glassPanel()
                .padding(.horizontal, 20)
            }

            if !library.data.history.isEmpty {
                Button("Limpar histórico") { library.clearHistory() }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .sheet(isPresented: $isAdding) { NewShortcutView() }
    }

    /// Favoritos primeiro, depois os usados há menos tempo.
    private var matches: [AppShortcut] {
        library.shortcuts
            .filter { category == nil || $0.category == category }
            .filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted { rank($0) > rank($1) }
    }

    private func rank(_ shortcut: AppShortcut) -> TimeInterval {
        let key = LibraryStore.key(for: shortcut)
        let used = library.lastUse(of: key)?.timeIntervalSince1970 ?? 0
        return used + (library.isFavorite(key) ? 1e12 : 0)
    }
}

private struct ShortcutRow: View {
    @Environment(SettingsStore.self) private var store
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var hasFailed = false
    let shortcut: AppShortcut

    var body: some View {
        HStack(spacing: 4) {
            Button(action: openPreferred) {
                HStack(spacing: 16) {
                    Image(systemName: shortcut.symbolName)
                        .font(.title3)
                        .foregroundStyle(NeonTheme.hologram)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortcut.name).font(.headline)
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(NeonTheme.inkSoft)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)
                .padding(.leading, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if shortcut.webURL != nil, shortcut.web != nil {
                Button("Abrir o app \(shortcut.name) no iPhone", systemImage: "arrow.up.forward.app", action: open)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(NeonTheme.inkSoft)
                    .frame(width: 44, height: 44)
            }
            if shortcut.category == .custom {
                Button("Excluir \(shortcut.name)", systemImage: "trash", role: .destructive) {
                    library.remove(shortcut)
                }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
            }
            FavoriteButton(key: LibraryStore.key(for: shortcut), name: shortcut.name)
        }
        .padding(.trailing, 8)
        .alert("Não foi possível abrir \(shortcut.name)", isPresented: $hasFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("O app pode não estar instalado, ou o endereço do atalho não é aceito pelo iOS.")
        }
    }

    private var detail: String {
        guard let date = library.lastUse(of: LibraryStore.key(for: shortcut)) else {
            if shortcut.experience == .pc { return "Tela cheia no VR, pelo seu PC" }
            return shortcut.webURL == nil ? "Abre no iPhone" : "Janela no VR"
        }
        return "Aberto " + date.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR")))
    }

    /// Quem tem versão web abre dentro do VR BOX OS.
    private func openPreferred() {
        guard shortcut.webURL != nil else {
            open()
            return
        }
        library.recordApp(shortcut)
        router.openInVR(shortcut, hasPC: store.settings.hasPC)
    }

    private func open() {
        guard let url = shortcut.url else {
            hasFailed = true
            return
        }
        openURL(url) { accepted in
            if accepted {
                library.recordApp(shortcut)
            } else {
                hasFailed = true
            }
        }
    }
}

private struct NewShortcutView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""

    var body: some View {
        let shortcut = AppShortcut.custom(name: name, address: address)
        NavigationStack {
            Form {
                Section {
                    TextField("Nome", text: $name)
                    TextField("Endereço", text: $address, prompt: Text("esquema:// ou site.com"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text("Use o URL Scheme divulgado pelo próprio app, ou o endereço de um site.")
                }
            }
            .navigationTitle("Novo atalho")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        if let shortcut { library.add(shortcut) }
                        dismiss()
                    }
                    .disabled(shortcut == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
