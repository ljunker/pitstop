import MapKit
import Observation

/// Ergebnis einer Ortssuche, das als Stopp übernommen werden kann.
struct SearchedPlace {
    let name: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D
}

@Observable
final class LocationSearchViewModel: NSObject, MKLocalSearchCompleterDelegate {
    var query = "" {
        didSet { completer.queryFragment = query }
    }
    private(set) var completions: [MKLocalSearchCompletion] = []
    private(set) var errorMessage: String?
    private(set) var isResolving = false

    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
    }

    /// Löst einen Vorschlag des Completers in einen konkreten Ort mit Koordinate auf.
    func resolve(_ completion: MKLocalSearchCompletion) async -> SearchedPlace? {
        isResolving = true
        defer { isResolving = false }
        do {
            let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
            guard let item = response.mapItems.first else {
                errorMessage = "Zu „\(completion.title)“ wurde kein Ort gefunden."
                return nil
            }
            errorMessage = nil
            return SearchedPlace(
                name: item.name ?? completion.title,
                subtitle: completion.subtitle,
                coordinate: item.placemark.coordinate
            )
        } catch {
            errorMessage = "Der Ort konnte nicht geladen werden. Prüfe deine Internetverbindung."
            return nil
        }
    }

    // MapKit ruft den Delegate auf dem Main Thread auf.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            completions = completer.results
            errorMessage = nil
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated {
            completions = []
            // Leere oder zu kurze Eingaben liefern ebenfalls Fehler, die kein Hinweis wert sind.
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                errorMessage = "Die Suche ist gerade nicht verfügbar."
            }
        }
    }
}
