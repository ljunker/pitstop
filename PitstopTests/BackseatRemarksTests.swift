import Foundation
import Testing
@testable import Pitstop

@Suite("Textpool des Beifahrers")
struct BackseatRemarksTests {
    private static let maximumWords = 14

    /// Alle Sätze mit ihrer Kategorie, für aussagekräftige Fehlermeldungen.
    private var everySentence: [(category: RemarkCategory, text: String)] {
        RemarkCategory.allCases.flatMap { category in
            (BackseatRemarks.pool[category] ?? []).map { (category, $0) }
        }
    }

    /// Wörter eines Satzes, klein geschrieben, ohne Satzzeichen und Platzhalter.
    private static func words(of text: String) -> [String] {
        var stripped = text
        for placeholder in RemarkPlaceholders.all {
            stripped = stripped.replacingOccurrences(of: placeholder, with: " ")
        }
        return stripped.lowercased()
            .split { !$0.isLetter && $0 != "'" }
            .map(String.init)
    }

    @Test("Jede Kategorie erreicht ihre Mindestanzahl, insgesamt mindestens vierhundert Sätze")
    func minimumCounts() {
        for category in RemarkCategory.allCases {
            let count = BackseatRemarks.pool[category]?.count ?? 0
            #expect(count >= category.minimumCount, "\(category.rawValue): \(count) von \(category.minimumCount)")
        }
        #expect(everySentence.count >= 400)
    }

    @Test("Keine doppelten Sätze, auch nicht über Kategorien hinweg")
    func noDuplicates() {
        var seen: [String: RemarkCategory] = [:]
        for (category, text) in everySentence {
            let key = Self.words(of: text).joined(separator: " ")
            if let other = seen[key] {
                Issue.record("Doppelt in \(category.rawValue) und \(other.rawValue): \(text)")
            }
            seen[key] = category
        }
    }

    @Test("Kein Satz enthält Richtungs- oder Manöverwörter")
    func noManeuverWords() {
        for (category, text) in everySentence {
            for word in Self.words(of: text) {
                if let stem = BackseatRemarks.forbiddenStems.first(where: { word.hasPrefix($0) }) {
                    Issue.record("\(category.rawValue): „\(word)“ beginnt mit „\(stem)“ in: \(text)")
                }
            }
        }
    }

    @Test("Die Wortliste erkennt Beugungen und Komposita")
    func forbiddenStemsMatchInflections() {
        let samples = ["Links", "rechts", "Wenden", "abbiegen", "Ausfahrt", "Spurwechsel", "Kreisverkehr", "zurück",
                       "anhalten", "Haltestelle", "bremsen", "Gas", "schneller", "Richtung", "Kreuzung", "abzweigen", "Stopp"]
        for sample in samples {
            let word = sample.lowercased()
            #expect(BackseatRemarks.forbiddenStems.contains { word.hasPrefix($0) }, "\(sample)")
        }
    }

    @Test("Gut aussprechbar: keine Ziffern, Abkürzungen oder Sonderzeichen, höchstens vierzehn Wörter")
    func pronounceable() {
        let allowedPunctuation: Set<Character> = [" ", ".", ",", "?", "!", "'"]
        for (category, text) in everySentence {
            var stripped = text
            for placeholder in RemarkPlaceholders.all {
                stripped = stripped.replacingOccurrences(of: placeholder, with: "X")
            }
            let odd = stripped.filter { !$0.isLetter && !allowedPunctuation.contains($0) }
            #expect(odd.isEmpty, "\(category.rawValue): Zeichen „\(odd)“ in: \(text)")
            #expect(text.split(separator: " ").count <= Self.maximumWords, "\(category.rawValue): zu lang: \(text)")
            #expect(text.last.map { ".?!".contains($0) } == true, "\(category.rawValue): Satzende fehlt: \(text)")
            #expect(!text.contains("  "), "\(category.rawValue): doppelte Leerzeichen: \(text)")
            #expect(!text.contains("{") || RemarkPlaceholders.all.contains { text.contains($0) },
                    "\(category.rawValue): unbekannter Platzhalter: \(text)")
        }
    }

    @Test("Keine Themen, die zu Leichtsinn animieren")
    func noRecklessTopics() {
        let topics = ["alkohol", "bier", "wein", "promille", "handy", "raser", "rasen", "vollgas", "drängel"]
        for (category, text) in everySentence {
            for word in Self.words(of: text) where topics.contains(where: { word.hasPrefix($0) }) {
                Issue.record("\(category.rawValue): „\(word)“ in: \(text)")
            }
        }
    }

    @Test("Platzhalter werden für null, eins und viele grammatisch eingesetzt", arguments: [0, 1, 2, 5, 21])
    func placeholdersFill(count: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let durations: [TimeInterval] = [0, 20 * 60, 61 * 60, 135 * 60]
        let hours = [0, 1, 6, 17, 23]
        for (category, template) in everySentence where template.contains("{") {
            for duration in durations {
                for hour in hours {
                    let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: 30)))
                    let context = RemarkContext(rerouteCount: count, tripDuration: duration, date: date, calendar: calendar)
                    let text = RemarkPlaceholders.fill(template, context: context)
                    #expect(!text.contains("{") && !text.contains("}"), "\(category.rawValue): \(text)")
                    #expect(!text.contains { $0.isNumber }, "\(category.rawValue): Ziffern in \(text)")
                    #expect(!text.contains(" Mal ") || text.contains("kein einziges Mal"), "\(category.rawValue): \(text)")
                    #expect(text.split(separator: " ").count <= Self.maximumWords + 3, "\(category.rawValue): zu lang: \(text)")
                }
            }
        }
    }

    @Test("Dauer und Uhrzeit stehen nur nach passender Präposition, damit der Dativ stimmt")
    func placeholderPrepositions() {
        for (category, template) in everySentence {
            let tokens = template.split(separator: " ").map { String($0) }
            for (index, token) in tokens.enumerated() {
                let allowed: Set<String>
                if token.hasPrefix(RemarkPlaceholders.duration) {
                    allowed = RemarkPlaceholders.durationPrepositions
                } else if token.hasPrefix(RemarkPlaceholders.time) {
                    allowed = RemarkPlaceholders.timePrepositions
                } else {
                    continue
                }
                let previous = index > 0 ? tokens[index - 1].lowercased() : ""
                #expect(allowed.contains(previous), "\(category.rawValue): „\(previous) \(token)“ in: \(template)")
            }
        }
    }

    @Test("Uhrzeit-Platzhalter nur in Uhrzeit-Kategorien, Dauer nur bei langer Fahrt")
    func placeholderCategories() {
        for (category, template) in everySentence {
            if template.contains(RemarkPlaceholders.time) {
                #expect([.lateNight, .earlyMorning, .rushHour].contains(category), "\(category.rawValue): \(template)")
            }
            if template.contains(RemarkPlaceholders.duration) {
                #expect(category == .longTripInterim, "\(category.rawValue): \(template)")
            }
        }
    }
}
