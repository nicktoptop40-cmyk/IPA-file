import SwiftUI

struct SettingsView: View {
    @Environment(SettingsStore.self) private var store
    @State private var isConfirmingReset = false

    var body: some View {
        @Bindable var store = store
        SectionScreen(title: "Ajustes", subtitle: "Salvos automaticamente neste iPhone") {
            SettingsGroup("Desempenho") {
                Picker("Qualidade gráfica", selection: $store.settings.quality) {
                    ForEach(GraphicsQuality.allCases) { quality in
                        Text(quality.label).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(store.settings.powerSaving)
                Toggle("Economia de energia", isOn: $store.settings.powerSaving)
                Text("Pausa a animação de fundo e usa a qualidade leve.")
                    .font(.footnote)
                    .foregroundStyle(NeonTheme.inkSoft)
            }
            SettingsGroup("Visual") {
                Toggle("Animar fundo", isOn: $store.settings.backgroundAnimation)
                    .disabled(store.settings.powerSaving)
                LabeledContent("Brilho neon") {
                    Slider(value: $store.settings.glowIntensity, in: 0...1)
                        .frame(maxWidth: 200)
                        .accessibilityLabel("Brilho neon")
                }
            }
            SettingsGroup("Sistema") {
                Toggle("Relógio de 24 horas", isOn: $store.settings.uses24HourClock)
                Toggle("Resposta tátil", isOn: $store.settings.hapticsEnabled)
                Button("Restaurar padrões", role: .destructive) {
                    isConfirmingReset = true
                }
                .frame(minHeight: 44)
            }
        }
        .confirmationDialog(
            "Restaurar todos os ajustes?", isPresented: $isConfirmingReset, titleVisibility: .visible
        ) {
            Button("Restaurar padrões", role: .destructive) { store.reset() }
            Button("Cancelar", role: .cancel) {}
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .font(.subheadline)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
        .padding(.horizontal, 20)
    }
}
