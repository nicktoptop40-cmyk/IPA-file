import SwiftUI

/// Moldura comum das telas: rolagem, título e espaço para a barra e o dock.
struct SectionScreen<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(NeonTheme.display(.largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(NeonTheme.inkSoft)
                }
                .padding(.horizontal, 20)
                content
            }
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, NeonTheme.barClearance)
            .padding(.bottom, NeonTheme.dockClearance)
        }
        .scrollIndicators(.hidden)
    }
}
