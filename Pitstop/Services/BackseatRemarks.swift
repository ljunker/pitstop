import Foundation

/// Textpool des „Bissigen Beifahrers“.
///
/// Regeln für jeden Satz (per Test abgesichert, siehe `BackseatRemarksTests`):
/// - höchstens etwa zwölf Wörter, gut aussprechbar: keine Ziffern, Abkürzungen oder Sonderzeichen
/// - keine Richtungs- oder Manöverwörter (`forbiddenStems`), damit nichts wie eine Anweisung klingt
/// - frech, nicht beleidigend; nichts zu Alkohol, Rasen oder Handy am Steuer
/// - Platzhalter siehe `RemarkPlaceholders`
nonisolated enum BackseatRemarks {
    /// Wortanfänge, die in keiner Bemerkung vorkommen dürfen. Verglichen wird mit dem Anfang
    /// jedes Worts (klein geschrieben), damit auch Beugungen und Komposita erfasst werden.
    static let forbiddenStems = [
        // Richtungen
        "links", "rechts", "geradeaus", "nord", "nörd", "süd", "west", "osten", "östlich", "richtung",
        // Manöver
        "wend", "abbieg", "abgebog", "bieg", "einbieg", "umkehr", "umdreh", "kehrt",
        "ausfahr", "auffahr", "abfahr", "abzweig", "kreuzung", "kreis", "spur",
        "einfädel", "einordn", "verlass", "überhol", "zurück",
        // Anhalten und Tempo
        "halt", "anhalt", "stopp", "brems", "gas", "schnell", "beschleunig", "tempo",
    ]

    static let pool: [RemarkCategory: [String]] = [:]
}
