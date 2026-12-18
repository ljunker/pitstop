# Pitstop

Roadtrip-Planer für iPhone. Plane Routen mit Zwischenstopps und Aufenthalten, berechne, wann du wo bist, und lass dich mit Live-Verkehr über alle Stopps ans Ziel navigieren.

## Funktionen

- **Trips planen** – Start, Ziel und beliebig viele Zwischenstopps, jeweils mit Aufenthaltsdauer. Stopps lassen sich umsortieren, per Tippen durch einen anderen Ort ersetzen und als benannte Favoriten merken.
- **Zwei Planungsmodi**
  - *Abfahrt um …*: Ab einer Abfahrtszeit vorwärts rechnen.
  - *Ankunft um …*: Von einer Wunsch-Ankunft rückwärts rechnen, optional mit Puffer.
- **Zeitplan** – Ankunft und Abfahrt je Stopp, Fahrzeit, Gesamtdauer und Strecke. Fahrzeiten berücksichtigen den zu erwartenden Verkehr zur jeweiligen Uhrzeit.
- **Karte** – Gesamte Route mit allen Stopps.
- **Reihenfolge optimieren** – Zwischenstopps (2–6) in die Reihenfolge mit der kürzesten Gesamtfahrzeit bringen; Start und Ziel bleiben.
- **Abfahrtserinnerung** – Mitteilung vor der geplanten Abfahrt. Bei „Ankunft um …“ wird die Abfahrt im Hintergrund mit aktuellem Verkehr neu berechnet.
- **Duplizieren, Rückfahrt, Vorlagen** – Trips kopieren, mit umgedrehten Stopps als Rückfahrt anlegen oder als Vorlage für wiederkehrende Fahrten sichern.
- **Export und Import** – Alle Trips, Vorlagen und Favoriten als JSON-Datei sichern (z. B. in „Dateien“ oder iCloud Drive) und wieder einlesen; vorhandene Einträge werden dabei übersprungen.
- **Teilen** – Trip mit Zeitplan und Apple-Maps-Link teilen, unterwegs die voraussichtliche Ankunft verschicken.
- **Live-Navigation**
  - Routenalternativen vergleichen und auswählen
  - Abbiegehinweise mit Sprachansagen
  - Automatische Neuberechnung beim Verlassen der Route
  - Hinweis auf schnellere Routen
  - Abgleich mit dem Zeitplan („Im Plan“ / „+12 min ggü. Plan“)
  - Weiterfahrt von Stopp zu Stopp
- **CarPlay** – Trip und nächsten Stopp im Auto wählen, Routenvorschau, Abbiegehinweise, Neuberechnung, schnellere Routen und Weiterfahrt. iPhone und CarPlay zeigen dieselbe Fahrt.
- **Einstellungen** – Maut und Autobahnen meiden, Sprachansagen, Umgang mit schnelleren Routen, Vorgaben für neue Trips, Kartendarstellung, Favoriten verwalten, Standortzugriff und Build-Infos.
- **Apple Maps** – Nächsten Stopp alternativ in Apple Maps öffnen.
- **Privat** – Alle Daten bleiben lokal auf dem Gerät. Kein Konto, kein Tracking, kein eigener Server.

## Voraussetzungen

- Xcode mit iOS-27-SDK
- Deployment Target: iOS 17.0
- iPhone und iPad

Keine externen Abhängigkeiten – nur Apple-Frameworks (SwiftUI, SwiftData, MapKit, CoreLocation, AVFoundation).

## Projektstruktur

```
Pitstop/
├── MyApp.swift                  App-Einstieg, SwiftData-Container
├── Models/                      SwiftData-Modelle
│   ├── Trip.swift               Trip mit geordneten Stopps
│   ├── Stop.swift               Stopp mit Koordinate und Aufenthalt
│   ├── FavoritePlace.swift      Gemerkte Orte
│   └── PlanningMode.swift       Vorwärts-/Rückwärtsplanung
├── Services/                    Logik, unabhängig von SwiftUI
│   ├── ScheduleCalculator.swift Zeitplan-Berechnung (vorwärts/rückwärts)
│   ├── TravelTimeProvider.swift Protokoll für Fahrzeit-Abfragen
│   ├── MapKitTravelTimeProvider.swift  MKDirections mit Cache und Drosselschutz
│   ├── RouteProvider.swift      Routen inkl. Alternativen für die Navigation
│   ├── RouteTracker.swift       GPS-Position → Fortschritt, Manöver, Off-Route
│   ├── LocationService.swift    CoreLocation-Wrapper
│   ├── VoiceGuidance.swift      Sprachansagen (AVSpeechSynthesizer)
│   ├── NavigationService.swift  Übergabe an Apple Maps
│   ├── NavigationSession.swift  Laufende Fahrt, geteilt von iPhone und CarPlay
│   ├── DepartureReminder.swift  Abfahrtserinnerung inkl. Hintergrundaktualisierung
│   ├── RouteOptimizer.swift     Beste Reihenfolge der Zwischenstopps
│   ├── TripSharing.swift        Texte zum Teilen
│   ├── TripArchive.swift        Export und Import von Trips und Favoriten als JSON
│   ├── AppSettings.swift        Einstellungen (UserDefaults)
│   └── RoutingError.swift       Fehler mit lesbaren Meldungen
├── CarPlay/                     CarPlay-Szene (Kartenvorlage, Führung, Karte)
├── ViewModels/
│   ├── TripPlannerViewModel.swift      Zeitplan inkl. Lade-/Fehlerzustand
│   ├── LiveNavigationViewModel.swift   Ablauf der Live-Navigation
│   └── LocationSearchViewModel.swift   Ortssuche (MKLocalSearch)
└── Views/                       SwiftUI-Views
    └── Settings/                Einstellungen mit Unterseiten

PitstopTests/                    Unit-Tests (Swift Testing)
```

### Architektur

- **SwiftData** speichert Trips, Stopps und Favoriten. Für Berechnungen wird ein `Trip` in einen unveränderlichen `PlanRequest` übersetzt, sodass die Logik unabhängig von SwiftData bleibt.
- **Protokolle statt MapKit-Typen**: `TravelTimeProvider` und `RouteProvider` kapseln MapKit, eigene `Sendable`-Typen (`Coordinate`, `RouteOption`, …) halten die Logik testbar. In Tests kommen Mocks zum Einsatz.
- **Drosselung**: Apple begrenzt `MKDirections`-Anfragen. `MapKitTravelTimeProvider` cacht Ergebnisse pro Etappe und 15-Minuten-Fenster, hält einen Mindestabstand zwischen Anfragen ein und wiederholt bei Drosselung einmal.
- **Concurrency**: Standard-Isolation `MainActor`; reine Logik ist `nonisolated`, der MapKit-Provider ist ein `actor`.

## Bauen und Starten

1. `Pitstop.xcodeproj` in Xcode öffnen.
2. Unter *Signing & Capabilities* das eigene Team auswählen.
3. Ziel (Simulator oder iPhone) wählen und mit **⌘R** starten.

Für die Live-Navigation im Simulator einen Standort setzen: *Features → Location* oder per Terminal:

```sh
xcrun simctl location booted set 48.13743,11.57549
```

### CarPlay

Für CarPlay braucht die App das Entitlement `com.apple.developer.carplay-maps`. Im Simulator genügt die Entitlements-Datei (*I/O → External Displays → CarPlay*). Auf echten Geräten muss Apple das Entitlement erst für das Team freischalten, sonst schlägt die Signierung fehl.

## Tests

Die Tests nutzen das Swift-Testing-Framework und laufen ohne Netzwerk über Mock-Provider.

- In Xcode: **⌘U**
- Im Terminal:

```sh
xcodebuild test -project Pitstop.xcodeproj -scheme Pitstop -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Abgedeckt sind u. a. die Zeitplan-Berechnung (vorwärts, rückwärts, Puffer, Aufenthalte) sowie Routen-Tracking, Neuberechnung und Ankunft in der Live-Navigation.

## Berechtigungen

| Berechtigung | Zweck |
|---|---|
| Standort (beim Verwenden) | Startpunkt vorschlagen, Live-Navigation |
| Hintergrundmodus `location` | Navigation läuft bei gesperrtem Bildschirm weiter |
| Hintergrundmodus `audio` | Sprachansagen im Hintergrund |
| Hintergrundmodus `fetch` | Abfahrtszeit für Erinnerungen mit aktuellem Verkehr neu berechnen |
| Mitteilungen | Abfahrtserinnerung (wird beim Einschalten erfragt) |

## Datenschutz

Pitstop erhebt keine personenbezogenen Daten. Trips werden ausschließlich lokal gespeichert. Für Ortssuche, Routen und Karten werden Suchbegriffe und Koordinaten an Apples Kartendienst (MapKit) übermittelt.

## Lizenz

© 2026 Lars Junker. Alle Rechte vorbehalten.
