import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Tela cheia de uma experiência: cena 3D e controles que somem sozinhos.
struct ExperienceView: View {
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let launch: ExperienceLaunch

    @State private var session: ExperienceSession?
    @State private var showsOverlay = true
    @State private var isPickingFile = false
    @State private var isSideBySide = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                VRSceneView(session: session)
                    .ignoresSafeArea()
                    .accessibilityLabel(session.kind.title)
                    .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                        // Nos jogos na tela, só o alto chama os botões: tocar no resto é jogar.
                        if session.isStereo || session.kind.category == nil || tap.location.y < 90 { showsOverlay = true }
                    })
                overlay(session)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear(perform: start)
        .onDisappear(perform: finish)
        .onChange(of: session?.wantsToClose) { _, isClosing in
            if isClosing == true { dismiss() }
        }
        .onChange(of: store.settings.trackingMode) {
            session?.startTracking()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { services.tracker.recenter() }
        }
        .task(id: showsOverlay) {
            // O jogo toma a tela toda: os botões somem e voltam com um toque no alto.
            guard showsOverlay, let session, session.isStereo || session.kind.category != nil, session.kind != .lens else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsOverlay = false }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.movie, .image]) { result in
            if case .success(let url) = result {
                (session?.experience as? CinemaExperience)?.open(url: url)
            }
        }
    }

    @ViewBuilder
    private func overlay(_ session: ExperienceSession) -> some View {
        let isVisible = showsOverlay || (!session.isStereo && session.kind.category == nil)
        let keepsClose = session.kind == .cilla && !session.isStereo
        let isPlaying = session.kind == .arena || session.kind == .space || session.kind == .gorilla
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Na tela inteira o jogo web fica com todos os toques, então o Fechar não some.
                OverlayButton(title: "Fechar", symbolName: "xmark") { dismiss() }
                    .opacity(isVisible ? 1 : (keepsClose ? 0.5 : 0))
                    .allowsHitTesting(isVisible || keepsClose)
                Spacer()
                Group {
                if store.settings.handTracking, services.hands.status != .off {
                    HStack(spacing: 8) {
                        Label(services.hands.status.label, systemImage: "hand.raised.fill")
                        QualityBars(quality: services.hands.quality)
                    }
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .foregroundStyle(NeonTheme.ink)
                        .background(Color.white.opacity(0.82), in: Capsule())
                }
                if store.settings.showsFPS {
                    Text("\(session.framesPerSecond) FPS")
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                if session.kind == .cinema {
                    OverlayButton(title: isSideBySide ? "Vídeo 3D lado a lado: ligado" : "Vídeo 3D lado a lado: desligado",
                                  symbolName: isSideBySide ? "rectangle.split.2x1.fill" : "rectangle.split.2x1") {
                        isSideBySide.toggle()
                        (session.experience as? CinemaExperience)?.setSideBySide(isSideBySide)
                    }
                    OverlayButton(title: "Escolher vídeo ou imagem", symbolName: "folder") { isPickingFile = true }
                }
                OverlayButton(title: "Centralizar visão", symbolName: "scope") { services.tracker.recenter() }
                OverlayButton(title: session.isStereo ? "Ver na tela inteira" : "Dividir para headset",
                              symbolName: session.isStereo ? "iphone" : "eyeglasses") {
                    session.isStereo.toggle()
                    showsOverlay = true
                }
                }
                .opacity(isVisible ? 1 : 0)
                .allowsHitTesting(isVisible)
            }
            .animation(.easeOut(duration: 0.25), value: isVisible)
            Spacer()
            if session.kind == .lens {
                LensControls()
            } else if !session.isStereo, store.settings.showsTouchControls, isPlaying {
                TouchControls(hub: services.controllers, showsShoulders: session.kind == .arena)
            }
        }
        .padding(16)
    }

    private func start() {
        guard session == nil else { return }
        var context = ExperienceContext(services: services, store: store, library: library, initialURL: launch.url)
        // Na primeira entrada no headset, alguns segundos de calibração vêm antes.
        let calibrates = launch.isStereo && launch.kind != .lens && launch.kind != .hands && store.settings.handTracking
            && !store.settings.hasCalibratedHands && AVCaptureDevice.default(for: .video) != nil
        if calibrates { context.afterCalibration = launch.kind }
        // A abertura toca nas áreas do sistema. Jogos começam direto.
        let isSystem = launch.kind == .apps || launch.kind == .home
        session = ExperienceSession(
            kind: calibrates ? .hands : launch.kind, isStereo: launch.isStereo, context: context,
            showsIntro: launch.isStereo && isSystem && store.settings.showsIntro
        )
        if !calibrates, launch.kind.category != nil { library.recordGame(launch.kind) }
        session?.startTracking()
        UIApplication.shared.isIdleTimerDisabled = true
        ScreenRotation.lockLandscape()
    }

    private func finish() {
        session?.close()
        session = nil
        UIApplication.shared.isIdleTimerDisabled = false
        ScreenRotation.unlock()
    }
}

/// Três barras na cor da qualidade do rastreamento.
private struct QualityBars: View {
    let quality: TrackingQuality

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(index < quality.rawValue ? Color(uiColor: quality.color) : NeonTheme.ink.opacity(0.15))
                    .frame(width: 4, height: CGFloat(7 + index * 5))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(quality.label)
    }
}

private struct OverlayButton: View {
    let title: String
    let symbolName: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: symbolName, action: action)
            .labelStyle(.iconOnly)
            .font(.headline)
            .foregroundStyle(NeonTheme.ink)
            .frame(width: 44, height: 44)
            .background(Color.white.opacity(0.82), in: Circle())
            .contentShape(Circle())
            .buttonStyle(.plain)
    }
}

/// Ajustes ópticos ao vivo sobre a cena de calibração.
private struct LensControls: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 20) {
            ValueSlider(title: "Separação", value: $store.settings.lens.separation, range: 50...76, format: ValueFormat.millimeters)
            ValueSlider(title: "Campo de visão", value: $store.settings.lens.fieldOfView, range: 60...110, format: ValueFormat.degrees)
            ValueSlider(title: "Distorção", value: $store.settings.lens.k1, range: 0...0.6, format: ValueFormat.percent)
            ValueSlider(title: "Escala", value: $store.settings.lens.scale, range: 0.6...1.3, format: ValueFormat.percent)
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(NeonTheme.ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
