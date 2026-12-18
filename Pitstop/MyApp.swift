import SwiftData
import SwiftUI

@main struct MyApp: App {
    @State private var session = NavigationSession.shared

    init() {
        DepartureReminder.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            TripListView()
                // An der Wurzel, damit auch eine in CarPlay gestartete Fahrt auf dem iPhone erscheint.
                .fullScreenCover(item: Binding(
                    get: { session.navigation },
                    set: { if $0 == nil { session.end() } }
                )) { navigation in
                    LiveNavigationView(navigation: navigation)
                }
        }
        .modelContainer(AppStore.container)
        .backgroundTask(.appRefresh(DepartureReminder.refreshTaskIdentifier)) {
            await DepartureReminder.shared.refreshUpcomingTrips()
        }
    }
}

/// Ein gemeinsamer Container für die iPhone-Oberfläche und die CarPlay-Szene.
enum AppStore {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Trip.self, FavoritePlace.self)
        } catch {
            fatalError("SwiftData-Container konnte nicht erstellt werden: \(error)")
        }
    }()
}
