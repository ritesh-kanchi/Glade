import CoreData
import Foundation
import GladeStore

/// Re-anchors codings and notes whose offsets no longer match `quotedText`
/// (for example, a coding made on old text while an edit was in flight).
/// Writes give the same result on every device; no records are created.
public struct Reanchorer {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    public enum Outcome: Equatable { case unchanged, moved, needsAttention }

    /// Checks one anchored item. Exactly one match of `quotedText` moves it;
    /// zero or several set `needsReanchor`.
    static func reanchor(
        turnText: String, range: NSRange, quoted: String
    ) -> (Outcome, NSRange) {
        let ns = turnText as NSString
        if range.location >= 0, range.end <= ns.length, range.length > 0,
            ns.substring(with: range) == quoted
        {
            return (.unchanged, range)
        }
        guard !quoted.isEmpty else { return (.needsAttention, range) }
        var matches: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let m = ns.range(of: quoted, options: [], range: search)
            if m.location == NSNotFound { break }
            matches.append(m)
            if matches.count > 1 { break }
            let next = m.location + 1
            search = NSRange(location: next, length: ns.length - next)
        }
        return matches.count == 1 ? (.moved, matches[0]) : (.needsAttention, range)
    }

    @discardableResult
    public func check(_ coding: Coding) -> Outcome {
        guard let turn = coding.turn else { return .unchanged }
        let (outcome, r) = Self.reanchor(turnText: turn.text, range: coding.range, quoted: coding.quotedText)
        switch outcome {
        case .unchanged: break
        case .moved:
            coding.startOffset = Int64(r.location)
            coding.endOffset = Int64(r.end)
            coding.needsReanchor = false
        case .needsAttention:
            coding.needsReanchor = true
        }
        return outcome
    }

    @discardableResult
    public func check(_ note: Note) -> Outcome {
        guard let turn = note.turn else { return .unchanged }
        let (outcome, r) = Self.reanchor(turnText: turn.text, range: note.range, quoted: note.quotedText)
        switch outcome {
        case .unchanged: break
        case .moved:
            note.startOffset = Int64(r.location)
            note.endOffset = Int64(r.end)
            note.needsReanchor = false
        case .needsAttention:
            note.needsReanchor = true
        }
        return outcome
    }

    /// Checks everything on a set of turns, codings, and notes, then saves.
    public func checkAll(turns: [SpeakerTurn], codings: [Coding], notes: [Note]) throws {
        var cs = Set(codings)
        var ns = Set(notes)
        for t in turns {
            cs.formUnion(t.codings)
            ns.formUnion(t.notes)
        }
        for c in cs { check(c) }
        for n in ns { check(n) }
        try ctx.save()
    }

    /// "Place again": the creator selects the new range. Pass the turn the
    /// selection was made in as `selectionTurn`: a selection in another turn is
    /// refused rather than applied at the same offsets in the item's own turn.
    public func placeAgain(_ coding: Coding, range: NSRange, in selectionTurn: SpeakerTurn? = nil) throws {
        if let selectionTurn, selectionTurn != coding.turn { throw CodingError.differentTurn }
        try CodingEditor(ctx).changeRange(coding, to: range)
    }

    public func placeAgain(_ note: Note, range: NSRange, in selectionTurn: SpeakerTurn? = nil) throws {
        guard let turn = note.turn else { return }
        if let selectionTurn, selectionTurn != turn { throw CodingError.differentTurn }
        guard range.length > 0 else { throw CodingError.emptyRange }
        guard range.location >= 0, range.end <= (turn.text as NSString).length else {
            throw CodingError.outOfBounds
        }
        note.startOffset = Int64(range.location)
        note.endOffset = Int64(range.end)
        note.quotedText = (turn.text as NSString).substring(with: range)
        note.needsReanchor = false
        try ctx.save()
    }
}
