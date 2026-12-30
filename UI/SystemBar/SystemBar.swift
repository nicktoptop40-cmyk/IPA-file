import SwiftUI

/// Conteúdo da barra: relógio, data, rastreamento, rede e bateria.
struct SystemBar: View {
    @Environment(AppServices.self) private var services
    @Environment(SettingsStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.caption.weight(.bold))
                .foregroundStyle(NeonTheme.inkSoft)
                .accessibilityHidden(true)
            clock
            Spacer(minLength: 4)
            indicators
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .glassPanel(radius: 26)
        .contentShape(Rectangle())
    }

    private var clock: some View {
        TimelineView(.everyMinute) { timeline in
            HStack(spacing: 10) {
                Text(ClockFormatter.time(timeline.date, uses24Hour: store.settings.uses24HourClock))
                    .font(NeonTheme.display(.headline))
                    .monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    Text(ClockFormatter.longDate(timeline.date))
                    Text(ClockFormatter.shortDate(timeline.date))
                }
                .font(.footnote)
                .foregroundStyle(NeonTheme.inkSoft)
            }
        }
    }

    private var indicators: some View {
        let battery = services.battery.reading
        let network = services.network.status
        let tracking = services.tracking
        return HStack(spacing: 12) {
            Image(systemName: tracking.symbolName)
                .foregroundStyle(tracking == .unavailable ? NeonTheme.inkSoft : NeonTheme.cyanDeep)
                .accessibilityLabel(tracking.label)
            Image(systemName: network.symbolName)
                .foregroundStyle(network == .offline ? NeonTheme.inkSoft : NeonTheme.cyanDeep)
                .accessibilityLabel(network.label)
            HStack(spacing: 4) {
                Text(battery.label).monospacedDigit()
                Image(systemName: battery.symbolName)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bateria")
            .accessibilityValue(battery.percent == nil ? "Desconhecida" : battery.label)
        }
        .font(.footnote.weight(.semibold))
        .fixedSize()
    }
}
