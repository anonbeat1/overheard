// Associa a posteriori una call all'evento del calendario più probabile, per orario e durata.
// Serve per le call senza titolo né invitati (registrate col calendario spento, o quando l'evento non c'era ancora).
// La logica è pura: gli eventi arrivano già convertiti in candidati, così si testa senza EventKit.
import Foundation

struct CalendarCandidate: Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

enum CalendarMatch {
    enum Confidence { case high, low }

    struct Suggestion: Equatable {
        let candidate: CalendarCandidate
        let score: Double
        let confidence: Confidence
    }

    /// Candidati ordinati dal più probabile, con punteggio da 0 a 1; sotto `minimum` non sono associabili.
    /// `callEnd` nil = fine sconosciuta (audio nel cloud): conta solo che la call sia iniziata dentro l'evento o poco prima.
    static func rank(callStart: Date, callEnd: Date?, candidates: [CalendarCandidate], minimum: Double = 0.3) -> [(candidate: CalendarCandidate, score: Double)] {
        candidates.compactMap { c -> (CalendarCandidate, Double)? in
            guard c.end > c.start else { return nil }
            let startGap = abs(callStart.timeIntervalSince(c.start))
            let coverage: Double
            if let callEnd, callEnd > callStart {
                let overlap = min(callEnd, c.end).timeIntervalSince(max(callStart, c.start))
                guard overlap > 0 else { return nil }
                // quanto della più corta sta dentro l'altra: una call di 20 minuti in un evento di un'ora conta come piena
                coverage = overlap / min(callEnd.timeIntervalSince(callStart), c.end.timeIntervalSince(c.start))
            } else {
                guard callStart >= c.start.addingTimeInterval(-10 * 60), callStart < c.end else { return nil }
                coverage = 1
            }
            // a parità di copertura vince l'evento che inizia più vicino (due riunioni una dopo l'altra)
            let score = coverage * (1 - min(startGap / 3600, 0.5))
            return score >= minimum ? (c, score) : nil
        }
        .sorted { $0.1 > $1.1 }
        .map { (candidate: $0.0, score: $0.1) }
    }

    /// Il suggerimento migliore. `.high` solo se è netto: punteggio alto e il secondo candidato staccato.
    static func best(callStart: Date, callEnd: Date?, candidates: [CalendarCandidate]) -> Suggestion? {
        let ranked = rank(callStart: callStart, callEnd: callEnd, candidates: candidates)
        guard let top = ranked.first else { return nil }
        let clear = top.score >= 0.7 && (ranked.dropFirst().first.map { top.score - $0.score >= 0.2 } ?? true)
        return Suggestion(candidate: top.candidate, score: top.score, confidence: clear ? .high : .low)
    }
}
