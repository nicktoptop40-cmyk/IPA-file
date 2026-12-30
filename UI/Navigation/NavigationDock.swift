import SwiftUI

struct NavigationDock: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppSection.allCases) { section in
                DockButton(section: section, isSelected: router.section == section) {
                    router.open(section)
                }
            }
        }
        .padding(6)
        .frame(maxWidth: 480)
        .glassPanel(radius: 30)
        .padding(.horizontal, 12)
    }
}

private struct DockButton: View {
    let section: AppSection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(height: 24)
                Text(section.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isSelected ? Color.white : NeonTheme.inkSoft)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                if isSelected {
                    Capsule().fill(NeonTheme.ink)
                    Capsule().strokeBorder(NeonTheme.hologram, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
