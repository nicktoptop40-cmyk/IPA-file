import Combine
import GameController
import Observation
import simd

/// Une as duas fontes reais de comandos: toque na tela e controle Bluetooth.
/// Nenhuma delas informa a posição do controle no espaço, então os modelos ficam em repouso.
@MainActor
@Observable
final class ControllerHub {
    private(set) var names: [String] = []
    /// Estado dos controles virtuais por toque.
    @ObservationIgnored var touch = ControllerInput()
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
            return touch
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
        return input.merged(with: touch)
    }

    private func refresh() {
        names = GCController.controllers().map { $0.vendorName ?? "Controle Bluetooth" }
    }
}
