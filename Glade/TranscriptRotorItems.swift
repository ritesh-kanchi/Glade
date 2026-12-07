import Foundation
import GladeStore

/// One stop for a VoiceOver rotor over the transcript: a range in the
/// transcript document and what VoiceOver says about it.
struct TranscriptRotorItem {
    let range: NSRange
    let label: String
}

extension WorkspaceModel {
    /// "Workarounds, by Ana: ‘I export to CSV’" (quote cut at 80 characters).
    func accessibilityDescription(of coding: Coding) -> String {
        "\(coding.code?.name ?? "Code"), by \(displayName(coding.coderID)): ‘\(Self.clip(coding.quotedText))’"
    }

    func accessibilityDescription(of note: Note) -> String {
        "Note by \(displayName(note.authorCoderID)): \(Self.clip(note.body))"
    }

    /// Visible codings (or notes) of the transcript, in document order, with
    /// ranges offset into the transcript document built from `turnRanges`.
    /// Codings that start at the same place (one excerpt with several
    /// codes) are one stop that names them all, since the rotor moves by
    /// position: "Workarounds, by Ana; Trust, by Ben: ‘…’".
    func rotorItems(
        notes: Bool, turnRanges: [(turn: SpeakerTurn, range: NSRange)]
    ) -> [TranscriptRotorItem] {
        if notes {
            return turnRanges.flatMap { tr in
                visibleNotes(in: tr.turn).map {
                    TranscriptRotorItem(range: Self.shift($0.range, by: tr.range), label: accessibilityDescription(of: $0))
                }
            }
            .sorted { $0.range.location < $1.range.location }
        }
        let codings = turnRanges.flatMap { tr in visibleCodings(in: tr.turn).map { (tr.range, $0) } }
        let byStart = Dictionary(grouping: codings) { Self.shift($0.1.range, by: $0.0).location }
        return byStart.keys.sorted().compactMap { start in
            guard let group = byStart[start], let longest = group.max(by: { $0.1.range.length < $1.1.range.length })
            else { return nil }
            let names = group.map { "\($0.1.code?.name ?? "Code"), by \(displayName($0.1.coderID))" }
            return TranscriptRotorItem(
                range: Self.shift(longest.1.range, by: longest.0),
                label: names.joined(separator: "; ") + ": ‘\(Self.clip(longest.1.quotedText))’")
        }
    }

    private static func shift(_ r: NSRange, by turn: NSRange) -> NSRange {
        NSRange(location: turn.location + r.location, length: r.length)
    }

    /// The next (or previous) item after a document offset; the first (or
    /// last) when there is no current item.
    static func rotorStep(_ items: [TranscriptRotorItem], from offset: Int?, forward: Bool) -> TranscriptRotorItem? {
        guard let offset else { return forward ? items.first : items.last }
        return forward ? items.first { $0.range.location > offset } : items.last { $0.range.location < offset }
    }

    private static func clip(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 80 ? String(t.prefix(80)) + "…" : t
    }
}
