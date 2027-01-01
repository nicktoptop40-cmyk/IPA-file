import Combine
import GameController
import Observation
import simd

/// Une as fontes reais de comandos: toque na tela, controle Bluetooth e gestos das mãos.
@MainActor
@Observable
final class ControllerHub {
    private(set) var names: [String] = []
    /// Estado dos controles virtuais por toque.
    @ObservationIgnored var touch = ControllerInput()
    /// Gestos lidos pela câmera: pinça e punho.
    @ObservationIgnored var hands = ControllerInput()
    /// Só o controle Bluetooth, para somar os botões dele à mira da mão.
    @ObservationIgnored private(set) var pad = ControllerInput()
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

    func start() {
        guard subscriptions.isEmpty else { return }
        refresh()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)
        }
    }

    func read() -> ControllerInput {
        guard let pad = (GCController.current ?? GCController.controllers().first)?.extendedGamepad else {
            pad = ControllerInput()
            return touch.merged(with: hands)
        }
        var input = ControllerInput()
        input.left = HandInput(
            stick: SIMD2(pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value),
            trigger: pad.leftTrigger.value, grip: pad.leftShoulder.value,
            primary: pad.buttonX.isPressed, secondary: pad.buttonY.isPressed,
            menu: pad.buttonOptions?.isPressed ?? false
        )
        input.right = HandInput(
            stick: SIMD2(pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value),
            trigger: pad.rightTrigger.value, grip: pad.rightShoulder.value,
            primary: pad.buttonA.isPressed, secondary: pad.buttonB.isPressed,
            menu: pad.buttonMenu.isPressed
        )
        let arrows = HandInput(stick: SIMD2(pad.dpad.xAxis.value, pad.dpad.yAxis.value))
        input.left = input.left.merged(with: arrows)
        self.pad = input
        return input.merged(with: touch).merged(with: hands)
    }

    private func refresh() {
        names = GCController.controllers().map { $0.vendorName ?? "Controle Bluetooth" }
    }
}
