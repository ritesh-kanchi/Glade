import CoreData
import Foundation
import GladeStore

/// A text change described as "replace `oldLength` UTF-16 units at `location`
/// with `newLength` units".
public struct TextChange: Equatable, Sendable {
    public let location: Int
    public let oldLength: Int
    public let newLength: Int
    public var delta: Int { newLength - oldLength }

    /// Finds the changed range by the longest common prefix and suffix.
    public static func between(_ old: String, _ new: String) -> TextChange? {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        if a == b { return nil }
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        return TextChange(location: p, oldLength: a.count - p - s, newLength: b.count - p - s)
    }

    /// Maps an excerpt range across this change using the anchoring rules:
    /// - edit entirely before: shift; entirely inside: move the end; entirely after: no change;
    /// - crossing a boundary: the excerpt grows to include the edited text;
    /// - an insertion exactly at the start goes before it; exactly at the end goes after it.
    public func map(_ r: NSRange) -> NSRange {
        let a = r.location
        let b = r.end
        let s = location
        let e = location + oldLength
        if oldLength == 0 {
            if s <= a { return NSRange(location: a + delta, length: r.length) }
            if s >= b { return r }
            return NSRange(location: a, length: r.length + delta)
        }
        if e <= a { return NSRange(location: a + delta, length: r.length) }
        if s >= b { return r }
        if s >= a, e <= b { return NSRange(location: a, length: r.length + delta) }
        // Crossing a boundary.
        let newStart = min(a, s)
        let newEnd = b >= e ? b + delta : s + newLength
        return NSRange(location: newStart, length: max(0, newEnd - newStart))
    }
}

/// The only code that saves `SpeakerTurn.text` after publish (G7). On every
/// edit it updates every coding and note on the turn in the same save.
public struct TurnEditService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    public func edit(_ turn: SpeakerTurn, newText: String) throws {
        guard let change = TextChange.between(turn.text, newText) else { return }
        let ns = newText as NSString
        for c in turn.codings {
            let r = change.map(c.range)
            c.startOffset = Int64(r.location)
            c.endOffset = Int64(r.end)
            c.quotedText = ns.substring(with: r)
            if r.length == 0 { c.needsReanchor = true }
        }
        for n in turn.notes {
            let r = change.map(n.range)
            n.startOffset = Int64(r.location)
            n.endOffset = Int64(r.end)
            n.quotedText = ns.substring(with: r)
            if r.length == 0 { n.needsReanchor = true }
        }
        turn.text = newText
        turn.textRevision += 1
        try ctx.save()
    }
}
