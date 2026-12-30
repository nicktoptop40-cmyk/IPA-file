import SwiftUI

/// Linha de filtros com seleção única. `nil` mostra tudo.
struct FilterChips<Value: Hashable & Identifiable>: View {
    let values: [Value]
    let label: (Value) -> String
    @Binding var selection: Value?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("Todos", isSelected: selection == nil) { selection = nil }
                ForEach(values) { value in
                    chip(label(value), isSelected: selection == value) { selection = value }
                }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : NeonTheme.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isSelected ? NeonTheme.ink : Color.white.opacity(0.6), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct FavoriteButton: View {
    @Environment(LibraryStore.self) private var library
    let key: String
    let name: String

    var body: some View {
        let isFavorite = library.isFavorite(key)
        Button {
            library.toggleFavorite(key)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? NeonTheme.violet : NeonTheme.inkSoft)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "Remover \(name) dos favoritos" : "Adicionar \(name) aos favoritos")
    }
}
