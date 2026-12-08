import SwiftData
import SwiftUI

/// Alle Favoriten: zum Umbenennen antippen, zum Löschen wischen.
struct FavoritesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FavoritePlace.name) private var favorites: [FavoritePlace]
    @State private var renaming: FavoritePlace?

    var body: some View {
        List {
            ForEach(favorites) { favorite in
                Button {
                    renaming = favorite
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(favorite.name)
                            .foregroundStyle(.primary)
                        if !favorite.subtitle.isEmpty {
                            Text(favorite.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityHint("Umbenennen")
            }
            .onDelete { offsets in
                offsets.map { favorites[$0] }.forEach(modelContext.delete)
            }
        }
        .overlay {
            if favorites.isEmpty {
                ContentUnavailableView(
                    "Keine Favoriten",
                    systemImage: "star",
                    description: Text("Wische in einem Trip auf einem Stopp nach rechts, um ihn als Favorit zu merken.")
                )
            }
        }
        .nameAlert("Favorit umbenennen", for: $renaming, initialName: \.name) { favorite, name in
            favorite.name = name
        }
        .toolbar {
            if !favorites.isEmpty {
                EditButton()
            }
        }
        .navigationTitle("Favoriten")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        FavoritesView()
    }
    .modelContainer(for: [Trip.self, FavoritePlace.self], inMemory: true)
}
