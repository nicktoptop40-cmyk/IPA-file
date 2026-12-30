import SwiftUI

/// Pareamento com o PC e entrada no SteamVR.
struct PCPanel: View {
    @Environment(SettingsStore.self) private var store
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @State private var showsGuide = false

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 14) {
            Label("Jogar em VR pelo PC", systemImage: "desktopcomputer")
                .font(NeonTheme.display(.title3))
            Text("O Roblox roda em VR no seu computador, pelo SteamVR, e aparece aqui no headset.")
                .font(.subheadline)
                .foregroundStyle(NeonTheme.inkSoft)
            ForEach(services.pc.computers) { computer in
                Button {
                    store.settings.pcHost = computer.name
                } label: {
                    Label(computer.name, systemImage: store.settings.pcHost == computer.name ? "checkmark.circle.fill" : "circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            field("Endereço do PC", text: $store.settings.pcHost, prompt: "192.168.0.10", keyboard: .numbersAndPunctuation)
            field("Código de 8 dígitos", text: $store.settings.pcCode, prompt: "00000000", keyboard: .numberPad)
                .onChange(of: store.settings.pcCode) { _, value in
                    let digits = String(value.filter { ("0"..."9").contains($0) }.prefix(8))
                    if digits != value { store.settings.pcCode = digits }
                }
            PrimaryButton(title: "Entrar em VR pelo PC", symbolName: "eyeglasses") { router.launch(.pc, stereo: true) }
                .disabled(!store.settings.hasPC)
                .opacity(store.settings.hasPC ? 1 : 0.5)
            SecondaryButton(title: "Como preparar o PC", symbolName: "questionmark.circle") { showsGuide = true }
        }
        .panelPadding()
        .onAppear { services.pc.search() }
        .onDisappear { services.pc.stopSearch() }
        .sheet(isPresented: $showsGuide) { PCGuide() }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote.weight(.semibold))
            TextField(title, text: text, prompt: Text(prompt))
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct PCGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Uma vez") {
                    Text("Baixe a pasta do driver no branch \"pc\" do projeto no GitHub.")
                    Text("Com o SteamVR fechado, abra Instalar.cmd. Ele mostra o endereço e o código.")
                    Text("Digite os dois aqui no app.")
                }
                Section("Para jogar") {
                    Text("Deixe o iPhone e o PC no mesmo Wi-Fi, de preferência de 5 GHz.")
                    Text("Abra o SteamVR no PC.")
                    Text("Escolha um jogo aqui. O PC abre o Roblox, que precisa estar com a sua conta.")
                    Text("No Roblox do PC, ligue Configurações > VR. Só alguns jogos funcionam bem em VR.")
                }
                Section("Comandos") {
                    Text("Pinça é o gatilho. O punho direito fechado segura objetos.")
                    Text("Feche o punho esquerdo e mova a mão para andar.")
                    Text("Um controle Bluetooth ligado ao iPhone também funciona.")
                }
            }
            .navigationTitle("Preparar o PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}
