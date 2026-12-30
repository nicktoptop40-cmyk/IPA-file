import SwiftUI

/// Controle virtual por toque. Grava direto no `ControllerHub`.
struct TouchControls: View {
    let hub: ControllerHub
    var showsShoulders = true

    var body: some View {
        HStack(alignment: .bottom) {
            HandControls(hand: .left, showsShoulders: showsShoulders) { hub.touch.left = $0 }
            Spacer(minLength: 12)
            HandControls(hand: .right, showsShoulders: showsShoulders) { hub.touch.right = $0 }
        }
        .onDisappear { hub.touch = ControllerInput() }
    }
}

private struct HandControls: View {
    let hand: Hand
    let showsShoulders: Bool
    let onChange: (HandInput) -> Void
    @State private var input = HandInput()

    var body: some View {
        VStack(spacing: 10) {
            if showsShoulders {
                HStack(spacing: 8) {
                    HoldButton(title: "Gatilho", isWide: true) { input.trigger = $0 ? 1 : 0 }
                    HoldButton(title: "Grip", isWide: true) { input.grip = $0 ? 1 : 0 }
                }
            }
            HStack(spacing: 12) {
                if hand == .left {
                    VirtualStick(value: $input.stick)
                    buttons
                } else {
                    buttons
                    VirtualStick(value: $input.stick)
                }
            }
        }
        .onChange(of: input) { _, value in onChange(value) }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            HoldButton(title: hand == .left ? "Y" : "B") { input.secondary = $0 }
            HoldButton(title: hand == .left ? "X" : "A") { input.primary = $0 }
        }
    }
}

private struct HoldButton: View {
    let title: String
    var isWide = false
    let onChange: (Bool) -> Void
    @GestureState private var isDown = false

    var body: some View {
        Text(title)
            .font(isWide ? .footnote.weight(.semibold) : .headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isDown ? Color.white : NeonTheme.ink)
            .frame(width: isWide ? 72 : 48, height: isWide ? 40 : 48)
            .background(isDown ? NeonTheme.ink : Color.white.opacity(0.75), in: Capsule())
            .overlay { Capsule().strokeBorder(NeonTheme.hologram, lineWidth: 1) }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, state, _ in state = true })
            .onChange(of: isDown) { _, value in onChange(value) }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
    }
}

private struct VirtualStick: View {
    @Binding var value: SIMD2<Float>
    @GestureState private var drag = CGSize.zero
    private let radius: CGFloat = 44

    var body: some View {
        let knob = clamped(drag)
        Circle()
            .fill(Color.white.opacity(0.55))
            .overlay { Circle().strokeBorder(NeonTheme.hologram, lineWidth: 1.2) }
            .overlay {
                Circle()
                    .fill(NeonTheme.ink)
                    .frame(width: 42, height: 42)
                    .offset(knob)
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).updating($drag) { gesture, state, _ in state = gesture.translation })
            .onChange(of: drag) { _, move in
                let limited = clamped(move)
                let reach = radius * 0.65
                value = SIMD2(Float(limited.width / reach), Float(-limited.height / reach))
            }
            .accessibilityElement()
            .accessibilityLabel("Analógico virtual")
    }

    private func clamped(_ move: CGSize) -> CGSize {
        let reach = radius * 0.65
        let length = hypot(move.width, move.height)
        guard length > reach else { return move }
        return CGSize(width: move.width / length * reach, height: move.height / length * reach)
    }
}
