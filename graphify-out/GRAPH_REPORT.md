# Graph Report - Pitstop  (2026-12-18)

## Corpus Check
- Corpus is ~47,263 words - fits in a single context window. You may not need a graph.

## Summary
- 1422 nodes · 3516 edges · 71 communities (57 shown, 14 thin omitted)
- Extraction: 88% EXTRACTED · 12% INFERRED · 0% AMBIGUOUS · INFERRED: 412 edges (avg confidence: 0.85)
- Token cost: 136,369 input · 0 output

## Community Hubs (Navigation)
- Neuronale Stimmen & Download
- Live-Navigation Tests & Geometrie
- LiveNavigationViewModel & CarPlay-Templates
- Modul-Imports & Voice-Tests
- Routenoptimierung & Teilen
- Beifahrer-Tests
- Beifahrer Statistik & Kategorien
- VoiceGuidance Ansagen
- CarPlay Navigationskoordinator
- Fahrzeit-Provider
- Zeitplanberechnung
- LiveNavigationView & Formatierung
- Beifahrer Kern & Drop-Gründe
- Zeitplan-Tests
- Beifahrer-Stimme Tests
- Trip-Modell & Grundtypen
- Abfahrtserinnerung
- CarPlay Manöver-Anzeige
- README Funktionsüberblick
- Modell-Downloader
- App-Einstellungen
- Beifahrer Textbausteine
- Trip-Detailansicht
- Systemsprachausgabe
- Neuronale Audioausgabe
- CarPlay Kartenansicht
- Favoriten
- Fehlertypen & Manifest
- Kokoro TTS Engine
- Standortdienst & Session
- Sprach-Rendering
- Ortssuche
- Beifahrer Ereignisse & Tuning
- Übergabe an Apple Maps
- CarPlay Scene-Delegates
- Beifahrer-Textpool Tests
- Ansage-Dringlichkeit & ResumeGate
- Zeitplan-Timeline-View
- Framework-Imports (CarPlay/MapKit)
- Planungsmodus
- MapKit Routing-Requests
- Trip-Archiv Import
- SpeechAnnouncing-Protokoll
- Stop-Rollen
- App-Store & Container
- Beifahrer Shuffle-Bags
- Trip-Archiv Tests
- Einstellungen & Datenschutz
- Trip-Liste
- Build-Info
- Stop-Zeile & Aufenthaltsdauer
- Schnellere-Route-Policy
- Routenauswahl-View
- Stop-Modell
- Archiv-Dokument (FileDocument)
- Routen-Cache
- Voice-Manifest-Skript
- Audio-Mix-Modus
- Entwickler-Einstellungen
- App-Einstieg
- App-Icon hell
- Standortzugriff-Zeile
- Planungs-Einstellungen
- Einstellungs-Tests
- App-Icon dunkel
- Neural-Zustand
- App-Icon getönt
- Render-Ziel
- Import-Fehler
- Karten-Einstellungen

## God Nodes (most connected - your core abstractions)
1. `LiveNavigationViewModel` - 80 edges
2. `VoiceGuidance` - 68 edges
3. `RemarkCategory` - 61 edges
4. `BackseatDriver` - 58 edges
5. `Trip` - 49 edges
6. `NeuralVoice` - 46 edges
7. `Coordinate` - 43 edges
8. `AppSettings` - 38 edges
9. `RouteOption` - 34 edges
10. `CarPlayNavigationCoordinator` - 33 edges

## Surprising Connections (you probably didn't know these)
- `.subtitle` --references--> `Trip`  [INFERRED]
  Pitstop/Views/TripListView.swift → Pitstop/Models/Trip.swift
- `BackseatRemarksTests` --references--> `RemarkCategory`  [EXTRACTED]
  PitstopTests/BackseatRemarksTests.swift → Pitstop/Services/BackseatDriver.swift
- `.everySentence` --references--> `RemarkCategory`  [EXTRACTED]
  PitstopTests/BackseatRemarksTests.swift → Pitstop/Services/BackseatDriver.swift
- `fix()` --references--> `LocationFix`  [EXTRACTED]
  PitstopTests/LiveNavigationTests.swift → Pitstop/Services/LocationService.swift
- `FakeSpeechEngine` --implements--> `NeuralSpeechEngine`  [EXTRACTED]
  PitstopTests/NeuralVoiceTests.swift → Pitstop/Services/NeuralSpeechEngine.swift

## Import Cycles
- None detected.

## Hyperedges (group relationships)
- **Testbarkeit durch Entkopplung von SwiftData und MapKit** — readme_planrequest, readme_protocols_over_mapkit, readme_mock_provider_tests, readme_concurrency_model [INFERRED 0.85]
- **Live-Navigation auf iPhone und CarPlay** — readme_live_navigation, readme_carplay, readme_shared_navigation_session, readme_voice_guidance, readme_route_tracking [INFERRED 0.85]
- **Navigation route motif: road with stops leading to destination pin** — pitstop_assets_xcassets_appicon_appiconset_appicon_dark_location_pin, pitstop_assets_xcassets_appicon_appiconset_appicon_dark_winding_road, pitstop_assets_xcassets_appicon_appiconset_appicon_dark_route_stops [INFERRED 0.85]
- **Navigation iconography: destination, road and stops** — pitstop_assets_xcassets_appicon_appiconset_appicon_light_map_pin, pitstop_assets_xcassets_appicon_appiconset_appicon_light_winding_road, pitstop_assets_xcassets_appicon_appiconset_appicon_light_stop_markers [INFERRED 0.85]

## Communities (71 total, 14 thin omitted)

### Community 0 - "Neuronale Stimmen & Download"
Cohesion: 0.05
Nodes (27): ModelDownloading, NeuralVoice, .gender, .id, martin, .preferredFallbackNames, .title, victoria (+19 more)

### Community 1 - "Live-Navigation Tests & Geometrie"
Cohesion: 0.08
Nodes (20): Geo, RouteStep, RouteTracker, .routeLength, BackseatNavigationTests, fix(), isClose(), line() (+12 more)

### Community 2 - "LiveNavigationViewModel & CarPlay-Templates"
Cohesion: 0.05
Nodes (20): LocationFix, RouteOption, RouteProvider, RouteProgress, LiveNavigationViewModel, .delay, FasterRouteOffer, .isFinalTarget (+12 more)

### Community 3 - "Modul-Imports & Voice-Tests"
Cohesion: 0.06
Nodes (16): AVFoundation, CoreLocation, Foundation, Observation, Pitstop, FakeAudioOutput, .isPlaying, FakeSpeechEngine (+8 more)

### Community 4 - "Routenoptimierung & Teilen"
Cohesion: 0.08
Nodes (12): RouteOptimization, .isImprovement, .timeSaved, RouteOptimizer, Pair, TripSharing, .tripMenu, linearProvider() (+4 more)

### Community 5 - "Beifahrer-Tests"
Cohesion: 0.16
Nodes (4): BackseatDriverTests, date(), TestClock, TestRandom

### Community 6 - "Beifahrer Statistik & Kategorien"
Cohesion: 0.07
Nodes (30): Statistics, .delivered, .expired, RemarkCategory, afterStageOne, arrival, arrivalAfterChaos, cancelled (+22 more)

### Community 7 - "VoiceGuidance Ansagen"
Cohesion: 0.13
Nodes (7): VoiceGuidance, .cachedRemarkCount, .isMuted, .isRendering, .isSpeaking, .sessionOptions, .systemVoice

### Community 9 - "Fahrzeit-Provider"
Cohesion: 0.14
Nodes (12): RoutePreferences, Coordinate, .clLocationCoordinate, LegEstimate, TimeAnchor, arrival, departure, TravelTimeProvider (+4 more)

### Community 10 - "Zeitplanberechnung"
Cohesion: 0.14
Nodes (16): ScheduleEntry, .id, .stay, ScheduleLeg, .id, .toIndex, TripSchedule, .arrivalDeviation (+8 more)

### Community 11 - "LiveNavigationView & Formatierung"
Cohesion: 0.10
Nodes (13): DistanceFormatting, DurationFormatting, LiveNavigationView, .body, .bottomPanel, .delayBadge, .guidancePanel, .location (+5 more)

### Community 12 - "Beifahrer Kern & Drop-Gründe"
Cohesion: 0.11
Nodes (15): BackseatDriver, .arrivalCategory, CategoryStatistics, .droppedTotal, DropReason, busy, chance, notPlayable (+7 more)

### Community 13 - "Zeitplan-Tests"
Cohesion: 0.21
Nodes (9): ScheduleCalculator, BackwardPlanningTests, departureTime(), fixedProvider(), ForwardPlanningTests, isClose(), ScheduleMiscTests, threeStops() (+1 more)

### Community 14 - "Beifahrer-Stimme Tests"
Cohesion: 0.17
Nodes (5): BackseatVoiceTests, Memory, Setup, HeldAudioOutput, waitUntil()

### Community 15 - "Trip-Modell & Grundtypen"
Cohesion: 0.15
Nodes (4): Trip, .planningMode, .planRequest, TripCopyTests

### Community 16 - "Abfahrtserinnerung"
Cohesion: 0.12
Nodes (5): BackgroundTasks, DepartureReminder, .center, .reminderBinding, UserNotifications

### Community 17 - "CarPlay Manöver-Anzeige"
Cohesion: 0.13
Nodes (7): CarPlayGuidance, Maneuver, Urgency, `continue`, execute, prepare, CarPlayGuidanceTests

### Community 18 - "README Funktionsüberblick"
Cohesion: 0.11
Nodes (19): Übergabe an Apple Maps, Berechtigungen und Hintergrundmodi (location, audio, fetch, Mitteilungen), CarPlay-Integration, Abfahrtserinnerung mit Hintergrund-Neuberechnung, Export und Import als JSON (Duplikate übersprungen), Favoriten (gemerkte Orte), Live-Navigation (Alternativen, Sprachansagen, Neuberechnung, Plan-Abgleich), Tests mit Swift Testing und Mock-Providern ohne Netzwerk (+11 more)

### Community 19 - "Modell-Downloader"
Cohesion: 0.11
Nodes (7): CryptoKit, ModelDownloader, ModelDownloadError, checksumMismatch, .errorDescription, httpStatus, ProgressTracker

### Community 20 - "App-Einstellungen"
Cohesion: 0.09
Nodes (20): AppSettings, .audioMixMode, .avoidHighways, .avoidTolls, .backseatDriverChatty, .backseatDriverEnabled, .defaultBufferMinutes, .defaultPlanningMode (+12 more)

### Community 21 - "Beifahrer Textbausteine"
Cohesion: 0.17
Nodes (3): GermanNumberWords, RemarkContext, RemarkPlaceholders

### Community 22 - "Trip-Detailansicht"
Cohesion: 0.13
Nodes (12): ReminderInputs, StopSearch, add, .id, replace, .title, TripDetailView, .body (+4 more)

### Community 23 - "Systemsprachausgabe"
Cohesion: 0.12
Nodes (4): os, SystemSpeech, .isSpeaking, SystemSpeechOutput

### Community 24 - "Neuronale Audioausgabe"
Cohesion: 0.14
Nodes (4): NeuralAudioOutput, NeuralAudioPlayer, PlaybackError, invalidFormat

### Community 26 - "Favoriten"
Cohesion: 0.15
Nodes (7): Array, FavoritePlace, LocationSearchView, .body, .matchingFavorites, PlaceLabel, .body

### Community 27 - "Fehlertypen & Manifest"
Cohesion: 0.13
Nodes (14): ModelManifest, File, PathError, .errorDescription, unsafePath, .totalSize, RoutingError, .errorDescription (+6 more)

### Community 28 - "Kokoro TTS Engine"
Cohesion: 0.14
Nodes (10): CoreML, KokoroTTS, KokoroFP16Engine, .unownedExecutor, NeuralSpeechEngine, NeuralSpeechEngines, NeuralSpeechError, .errorDescription (+2 more)

### Community 29 - "Standortdienst & Session"
Cohesion: 0.16
Nodes (3): LocationService, NavigationSession, .isActive

### Community 31 - "Ortssuche"
Cohesion: 0.15
Nodes (4): LocationSearchViewModel, .query, SearchedPlace, StopEditingTests

### Community 32 - "Beifahrer Ereignisse & Tuning"
Cohesion: 0.15
Nodes (12): Tuning, BackseatEvent, cancelled, fasterRouteAccepted, longStretch, longTripInterim, reachedDestination, reachedStop (+4 more)

### Community 33 - "Übergabe an Apple Maps"
Cohesion: 0.19
Nodes (4): PlanRequest, .targetWaypoint, TripPlannerViewModel, .scheduleSection

### Community 35 - "Beifahrer-Textpool Tests"
Cohesion: 0.17
Nodes (3): BackseatRemarks, BackseatRemarksTests, .everySentence

### Community 36 - "Ansage-Dringlichkeit & ResumeGate"
Cohesion: 0.17
Nodes (6): AnnouncementUrgency, immediate, normal, ResumeGate, SystemVoiceCandidate, FallbackVoiceTests

### Community 37 - "Zeitplan-Timeline-View"
Cohesion: 0.21
Nodes (9): ScheduleSummaryView, .body, ScheduleTimelineView, .body, .spansMultipleDays, TimelineLegRow, .body, TimelineStopRow (+1 more)

### Community 38 - "Framework-Imports (CarPlay/MapKit)"
Cohesion: 0.16
Nodes (6): CarPlay, MapKit, MKPolyline, .coordinates, NavigationService, UIKit

### Community 39 - "Planungsmodus"
Cohesion: 0.16
Nodes (7): PlanningMode, arrival, departure, .id, .title, FavoriteRecord, StopRecord

### Community 41 - "Trip-Archiv Import"
Cohesion: 0.29
Nodes (3): TripArchive, ImportResult, TripRecord

### Community 43 - "Stop-Rollen"
Cohesion: 0.15
Nodes (8): StopRole, destination, start, .symbol, .tint, .title, waypoint, .markerSymbol

### Community 44 - "App-Store & Container"
Cohesion: 0.22
Nodes (6): AppStore, FavoritesView, .body, SwiftData, SwiftUI, UniformTypeIdentifiers

### Community 47 - "Einstellungen & Datenschutz"
Cohesion: 0.23
Nodes (5): PrivacyView, .body, SettingsView, .body, TransferMessage

### Community 48 - "Trip-Liste"
Cohesion: 0.24
Nodes (5): TripListView, .body, TripRow, .body, .subtitle

### Community 49 - "Build-Info"
Cohesion: 0.24
Nodes (8): .manifest, BuildInfo, .build, .bundleIdentifier, .configuration, .feedbackURL, .supportsCarPlay, .version

### Community 50 - "Stop-Zeile & Aufenthaltsdauer"
Cohesion: 0.20
Nodes (7): StayDurationPicker, .body, .minutes, .options, StopRowView, .body, .place

### Community 51 - "Schnellere-Route-Policy"
Cohesion: 0.20
Nodes (9): FasterRoutePolicy, automatic, fiveMinutes, .id, .minimumSaving, off, tenMinutes, threeMinutes (+1 more)

### Community 52 - "Routenauswahl-View"
Cohesion: 0.24
Nodes (6): RouteChoiceView, .body, RouteOptionRow, .body, .extraTime, .subtitle

### Community 53 - "Stop-Modell"
Cohesion: 0.33
Nodes (3): Stop, .coordinate, .sortedStops

### Community 55 - "Routen-Cache"
Cohesion: 0.32
Nodes (5): CacheKey, Kind, arrival, departure, .body

### Community 57 - "Audio-Mix-Modus"
Cohesion: 0.29
Nodes (5): AudioMixMode, duck, .id, interrupt, .title

### Community 58 - "Entwickler-Einstellungen"
Cohesion: 0.29
Nodes (4): CarPlayConnection, DeveloperSettingsView, .carPlay, .statistics

### Community 60 - "App-Icon hell"
Cohesion: 0.40
Nodes (6): Pitstop App Icon (Light), Blue-Teal Gradient Background, Red Map Pin Destination Marker, Route with Pit Stops (App Concept), Yellow Stop Markers Along Route, Winding Road Route

### Community 62 - "Standortzugriff-Zeile"
Cohesion: 0.33
Nodes (4): LocationAccessRow, .body, .content, .statusText

### Community 63 - "Planungs-Einstellungen"
Cohesion: 0.33
Nodes (3): PlanningSettingsView, .body, .defaultStay

### Community 65 - "App-Icon dunkel"
Cohesion: 0.50
Nodes (5): AppIcon (Dark Variant), Dark Teal Gradient Background (Dark Mode Palette), Coral Location Pin (Destination Marker), Yellow Waypoint/Stop Markers on Road, Winding Road with Yellow Dashed Center Line

### Community 66 - "Neural-Zustand"
Cohesion: 0.40
Nodes (5): NeuralState, inactive, loading, ready, suspended

### Community 67 - "App-Icon getönt"
Cohesion: 0.67
Nodes (3): AppIcon (tinted variant): map pin above winding road with stops, monochrome, Location pin motif (destination marker), Winding road with circular stop markers (journey / pit stops)

### Community 68 - "Render-Ziel"
Cohesion: 0.50
Nodes (4): RenderTarget, announcement, remark, reservedRemark

### Community 69 - "Import-Fehler"
Cohesion: 0.67
Nodes (3): ImportError, .errorDescription, unsupportedVersion

## Knowledge Gaps
- **224 isolated node(s):** ``continue``, `prepare`, `execute`, `departure`, `arrival` (+219 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 431 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **14 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `VoiceGuidance` connect `VoiceGuidance Ansagen` to `Neuronale Stimmen & Download`, `Modul-Imports & Voice-Tests`, `LiveNavigationView & Formatierung`, `Beifahrer-Stimme Tests`, `Systemsprachausgabe`, `Neuronale Audioausgabe`, `Kokoro TTS Engine`, `Standortdienst & Session`, `Sprach-Rendering`, `Ansage-Dringlichkeit & ResumeGate`, `SpeechAnnouncing-Protokoll`, `Audio-Mix-Modus`, `Neural-Zustand`, `Render-Ziel`?**
  _High betweenness centrality (0.129) - this node is a cross-community bridge._
- **Are the 3 inferred relationships involving `LiveNavigationViewModel` (e.g. with `.render()` and `.arrivalPanel()`) actually correct?**
  _`LiveNavigationViewModel` has 3 INFERRED edges - model-reasoned connections that need verification._
- **What connects ``continue``, `prepare`, `execute` to the rest of the system?**
  _224 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `Neuronale Stimmen & Download` be split into smaller, more focused modules?**
  _Cohesion score 0.05459770114942529 - nodes in this community are weakly interconnected._
- **Why does `NeuralVoice` connect `Neuronale Stimmen & Download` to `Modul-Imports & Voice-Tests`, `VoiceGuidance Ansagen`, `Fahrzeit-Provider`, `Zeitplanberechnung`, `App-Einstellungen`, `Beifahrer Textbausteine`, `Systemsprachausgabe`, `Fehlertypen & Manifest`, `Kokoro TTS Engine`, `Ansage-Dringlichkeit & ResumeGate`, `Build-Info`, `Audio-Mix-Modus`?**
  _High betweenness centrality (0.112) - this node is a cross-community bridge._
- **Are the 2 inferred relationships involving `VoiceGuidance` (e.g. with `NavigationSession` and `.guidancePanel`) actually correct?**
  _`VoiceGuidance` has 2 INFERRED edges - model-reasoned connections that need verification._
- **Should `Live-Navigation Tests & Geometrie` be split into smaller, more focused modules?**
  _Cohesion score 0.08202716823406478 - nodes in this community are weakly interconnected._