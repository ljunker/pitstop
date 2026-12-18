import MapKit
import SwiftData
import SwiftUI

struct LocationSearchView: View {
    var title = "Stopp hinzufügen"
    let onSelect: (SearchedPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FavoritePlace.name) private var favorites: [FavoritePlace]
    @State private var viewModel = LocationSearchViewModel()
    @State private var renamingFavorite: FavoritePlace?

    var body: some View {
        NavigationStack {
            List {
                if let message = viewModel.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if !matchingFavorites.isEmpty {
                    Section("Favoriten") {
                        ForEach(matchingFavorites) { favorite in
                            Button {
                                select(favorite)
                            } label: {
                                PlaceLabel(title: favorite.name, subtitle: favorite.subtitle, systemImage: "star.fill")
                            }
                            .swipeActions(edge: .leading) {
                                Button("Umbenennen", systemImage: "pencil") {
                                    renamingFavorite = favorite
                                }
                                .tint(.blue)
                            }
                        }
                        .onDelete { offsets in
                            offsets.map { matchingFavorites[$0] }.forEach(modelContext.delete)
                        }
                    }
                }

                if !viewModel.completions.isEmpty {
                    Section("Suchergebnisse") {
                        ForEach(viewModel.completions, id: \.self) { completion in
                            Button {
                                select(completion)
                            } label: {
                                PlaceLabel(title: completion.title, subtitle: completion.subtitle, systemImage: "mappin.and.ellipse")
                            }
                        }
                    }
                }
            }
            .overlay {
                if viewModel.isResolving {
                    ProgressView()
                }
            }
            .searchable(
                text: $viewModel.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Adresse oder Ort suchen"
            )
            .nameAlert("Favorit umbenennen", for: $renamingFavorite, initialName: \.name) { favorite, name in
                favorite.name = name
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }

    /// Ohne Suchtext alle Favoriten, sonst nur passende.
    private var matchingFavorites: [FavoritePlace] {
        let query = viewModel.query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return favorites }
        return favorites.filter {
            $0.name.localizedStandardContains(query) || $0.subtitle.localizedStandardContains(query)
        }
    }

    private func select(_ favorite: FavoritePlace) {
        onSelect(SearchedPlace(
            name: favorite.name,
            subtitle: favorite.subtitle,
            coordinate: CLLocationCoordinate2D(latitude: favorite.latitude, longitude: favorite.longitude)
        ))
        dismiss()
    }

    private func select(_ completion: MKLocalSearchCompletion) {
        Task {
            if let place = await viewModel.resolve(completion) {
                onSelect(place)
                dismiss()
            }
        }
    }
}

private struct PlaceLabel: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(systemImage == "star.fill" ? .yellow : .secondary)
        }
    }
}
