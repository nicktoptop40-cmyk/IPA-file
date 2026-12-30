import SwiftUI

struct HomeView: View {
    var body: some View {
        SectionScreen(title: "VR BOX OS", subtitle: "Neon White Ultimate") {
            SectionCarousel()
            DeviceStatusPanel()
        }
    }
}

/// Painéis flutuantes que giram em profundidade conforme a rolagem.
private struct SectionCarousel: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tilt: Double = reduceMotion ? 0 : 32
        ScrollView(.horizontal) {
            LazyHStack(spacing: 16) {
                ForEach(AppSection.allCases.filter { $0 != .home }) { section in
                    Button {
                        router.open(section)
                    } label: {
                        SectionCard(section: section)
                    }
                    .buttonStyle(.plain)
                    .scrollTransition(.interactive, axis: .horizontal) { card, phase in
                        card
                            .rotation3DEffect(
                                .degrees(phase.value * -tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.6
                            )
                            .opacity(1 - abs(phase.value) * 0.35)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(height: 210)
    }
}

private struct SectionCard: View {
    let section: AppSection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: section.symbolName)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(NeonTheme.hologram)
                .frame(height: 52)
            Spacer(minLength: 0)
            Text(section.title)
                .font(NeonTheme.display(.title3))
            Text(section.summary)
                .font(.footnote)
                .foregroundStyle(NeonTheme.inkSoft)
                .lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        .padding(20)
        .frame(width: 236, height: 210, alignment: .leading)
        .glassPanel()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Recursos medidos neste aparelho, sem valores fixos.
private struct DeviceStatusPanel: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let capabilities = services.capabilities
        VStack(alignment: .leading, spacing: 12) {
            Text("Este aparelho")
                .font(.headline)
            row("Rastreamento", services.tracking == .unavailable ? "Liga ao abrir uma cena" : services.tracking.label)
            row("Rede", services.network.status.label)
            row("Sensores 3DOF", capabilities.supports3DOF ? "Compatível" : "Sem suporte")
            row("6DOF por ARKit", capabilities.supports6DOF ? "Compatível" : "Sem suporte")
            row("Controle Bluetooth", services.controllers.names.first ?? "Nenhum conectado")
            row("GPU", capabilities.gpuName ?? "Não identificada")
            row("Tela", "até \(capabilities.maximumFPS) Hz")
            row("Memória", capabilities.memoryGB.formatted(.number.precision(.fractionLength(1))) + " GB")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
        .padding(.horizontal, 20)
    }

    private func row(_ name: String, _ value: String) -> some View {
        LabeledContent(name) {
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(NeonTheme.ink)
        }
        .font(.subheadline)
        .foregroundStyle(NeonTheme.inkSoft)
    }
}
