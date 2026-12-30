import SwiftUI

struct PrimaryButton: View {
    let title: String
    let symbolName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbolName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(NeonTheme.ink, in: Capsule())
                .overlay { Capsule().strokeBorder(NeonTheme.hologram, lineWidth: 1.5) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SecondaryButton: View {
    let title: String
    let symbolName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbolName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(NeonTheme.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.white.opacity(0.7), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Rótulo, valor atual e controle deslizante.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .monospacedDigit()
                    .fontWeight(.semibold)
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
    }
}

enum ValueFormat {
    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
    static func millimeters(_ value: Double) -> String { "\(Int(value.rounded())) mm" }
    static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "pt_BR"))) + " s"
    }
    static func factor(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "pt_BR"))) + "x"
    }
}
