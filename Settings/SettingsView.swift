import AVFoundation
import PhotosUI
import SwiftUI

struct SettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @State private var isConfirmingReset = false
    @State private var photo: PhotosPickerItem?
    @State private var hasPhoto = EnvironmentPhoto.exists
    @State private var photoFailed = false

    var body: some View {
        @Bindable var store = store
        SectionScreen(title: "Ajustes", subtitle: "Salvos automaticamente neste iPhone") {
            SettingsGroup("Rastreamento") {
                Picker("Modo de rastreamento", selection: $store.settings.trackingMode) {
                    ForEach(TrackingMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!services.capabilities.supports6DOF)
                SettingsNote(trackingNote)
                ValueSlider(title: "Sensibilidade", value: $store.settings.sensitivity, range: 0.5...2, format: ValueFormat.factor)
                ValueSlider(title: "Suavização", value: $store.settings.smoothing, range: 0...1, format: ValueFormat.percent)
                Toggle("Reduzir deriva com a bússola", isOn: $store.settings.driftCorrection)
            }
            SettingsGroup("Mãos") {
                Toggle("Usar as mãos pela câmera", isOn: $store.settings.handTracking)
                SettingsNote("Pinça clica, indicador aponta, punho segura janelas e mão aberta parada abre o menu. As imagens ficam no iPhone.")
                Picker("Aparência das mãos", selection: $store.settings.handStyle) {
                    ForEach(HandStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                ValueSlider(title: "Estabilidade", value: $store.settings.handSmoothing, range: 0...1, format: ValueFormat.percent)
                ValueSlider(title: "Tamanho da mão", value: $store.settings.handScale, range: 0.75...1.25, format: ValueFormat.percent)
                Toggle("Reforço por cor", isOn: $store.settings.colorTracking)
                SettingsNote("Aprende a cor da sua mão e mede o movimento em cada foto da câmera, entre as respostas do MediaPipe.")
                Toggle("Economizar bateria sem mãos à vista", isOn: $store.settings.handPowerSaving)
                SecondaryButton(title: "Calibrar mãos", symbolName: "hand.raised.fill") { router.launch(.hands, stereo: true) }
            }
            SettingsGroup("Ambiente") {
                Toggle("Abertura ao entrar no Modo VR", isOn: $store.settings.showsIntro)
                Picker("Ambiente da Central e dos Apps", selection: $store.settings.environment) {
                    ForEach(EnvironmentKind.allCases.filter { $0 != .photo || hasPhoto }) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Escolher foto 360°", systemImage: "photo")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                SettingsNote(photoFailed ? "Não foi possível abrir essa foto. Tente outra."
                    : "Use uma foto panorâmica com o dobro da largura em relação à altura. Ela fica só neste iPhone.")
            }
            SettingsGroup("Controles") {
                Toggle("Mostrar controles na tela", isOn: $store.settings.showsTouchControls)
                ValueSlider(title: "Tempo de seleção pelo olhar", value: $store.settings.gazeDwell, range: 0.6...3, format: ValueFormat.seconds)
                SecondaryButton(title: "Ver e testar controles", symbolName: "dpad") { router.open(.controllers) }
            }
            SettingsGroup("Tela do headset") {
                ValueSlider(title: "Separação das lentes", value: $store.settings.lens.separation, range: 50...76, format: ValueFormat.millimeters)
                ValueSlider(title: "Campo de visão", value: $store.settings.lens.fieldOfView, range: 60...110, format: ValueFormat.degrees)
                ValueSlider(title: "Escala da imagem", value: $store.settings.lens.scale, range: 0.6...1.3, format: ValueFormat.percent)
                ValueSlider(title: "Centro horizontal", value: $store.settings.lens.horizontalOffset, range: -0.15...0.15, format: ValueFormat.percent)
                ValueSlider(title: "Centro vertical", value: $store.settings.lens.verticalOffset, range: -0.15...0.15, format: ValueFormat.percent)
                ValueSlider(title: "Distorção", value: $store.settings.lens.k1, range: 0...0.6, format: ValueFormat.percent)
                ValueSlider(title: "Distorção nas bordas", value: $store.settings.lens.k2, range: 0...0.4, format: ValueFormat.percent)
                HStack(spacing: 10) {
                    SecondaryButton(title: "Padrão", symbolName: "arrow.counterclockwise") {
                        store.settings.lens = store.settings.headset.lens ?? .vrBox
                    }
                    SecondaryButton(title: "Calibrar", symbolName: "circle.grid.cross") { router.launch(.lens, stereo: true) }
                }
            }
            SettingsGroup("Áudio") {
                Toggle("Efeitos sonoros", isOn: $store.settings.soundEnabled)
                ValueSlider(title: "Volume", value: $store.settings.volume, range: 0...1, format: ValueFormat.percent)
                SecondaryButton(title: "Ouvir", symbolName: "speaker.wave.2") {
                    services.sound.play(.discover, settings: store.settings)
                }
                .disabled(!store.settings.soundEnabled)
            }
            SettingsGroup("Desempenho e energia") {
                Picker("Qualidade gráfica", selection: $store.settings.quality) {
                    ForEach(GraphicsQuality.allCases) { quality in
                        Text(quality.label).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(store.settings.powerSaving)
                Toggle("Economia de energia", isOn: $store.settings.powerSaving)
                SettingsNote("Pausa a animação de fundo e usa a qualidade leve. O app também faz isso se o iPhone esquentar.")
                Toggle("Mostrar quadros por segundo", isOn: $store.settings.showsFPS)
            }
            SettingsGroup("Aparência e sistema") {
                Toggle("Animar fundo", isOn: $store.settings.backgroundAnimation)
                    .disabled(store.settings.powerSaving)
                ValueSlider(title: "Brilho neon", value: $store.settings.glowIntensity, range: 0...1, format: ValueFormat.percent)
                Toggle("Relógio de 24 horas", isOn: $store.settings.uses24HourClock)
                Toggle("Resposta tátil", isOn: $store.settings.hapticsEnabled)
            }
            SettingsGroup("Compatibilidade") {
                CompatibilityRow("Sensores 3DOF", isSupported: services.capabilities.supports3DOF)
                CompatibilityRow("6DOF pela câmera", isSupported: services.capabilities.supports6DOF)
                CompatibilityRow("Gráficos Metal", isSupported: services.capabilities.gpuName != nil)
                CompatibilityRow("Mãos pela câmera", isSupported: AVCaptureDevice.default(for: .video) != nil)
                LabeledContent("GPU", value: services.capabilities.gpuName ?? "Não identificada")
                LabeledContent("Tela", value: "até \(services.capabilities.maximumFPS) Hz")
                SettingsNote("Os valores de lente são um ponto de partida. Cada headset pode exigir outra calibração.")
                Button("Restaurar padrões", role: .destructive) {
                    isConfirmingReset = true
                }
                .frame(minHeight: 44)
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                let isSaved = data.map(EnvironmentPhoto.save) ?? false
                photoFailed = !isSaved
                photo = nil
                guard isSaved else { return }
                hasPhoto = true
                store.settings.environment = .photo
            }
        }
        .confirmationDialog(
            "Restaurar todos os ajustes?", isPresented: $isConfirmingReset, titleVisibility: .visible
        ) {
            Button("Restaurar padrões", role: .destructive) { store.reset() }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var trackingNote: String {
        if services.tracker.isCameraDenied {
            return "O 6DOF precisa da câmera. Libere o acesso em Ajustes do iPhone > VR BOX OS."
        }
        return store.settings.trackingMode == .sixDOF
            ? "O 6DOF acompanha seus passos pela câmera traseira. A tampa do headset não pode cobrir a câmera."
            : "O 3DOF acompanha para onde você olha, mas não seus passos."
    }
}

private struct SettingsNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(NeonTheme.inkSoft)
    }
}

private struct CompatibilityRow: View {
    let title: String
    let isSupported: Bool

    init(_ title: String, isSupported: Bool) {
        self.title = title
        self.isSupported = isSupported
    }

    var body: some View {
        LabeledContent(title) {
            Label(isSupported ? "Compatível" : "Sem suporte",
                  systemImage: isSupported ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(isSupported ? NeonTheme.cyanDeep : NeonTheme.inkSoft)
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
        .panelPadding()
    }
}
