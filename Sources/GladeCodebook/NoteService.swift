import CoreData
import Foundation
import GladeStore

/// Notes on any excerpt range (G14). Notes belong to the excerpt (turn and
/// range), not to a coding, so removing codings never removes notes. Notes are
/// never sent to any model: `SharedText` has no creator for them.
public struct NoteService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    @discardableResult
    public func create(on turn: SpeakerTurn, range: NSRange, body: String) throws -> Note {
        let length = (turn.text as NSString).length
        guard range.length > 0 else { throw CodingError.emptyRange }
        guard range.location >= 0, range.end <= length else { throw CodingError.outOfBounds }
        guard let project = turn.transcript?.project else { throw CodingError.missingTurn }
        let note = ctx.controller.insertCloud(Note.self, project: project, in: ctx.context)
        note.turn = turn
        note.startOffset = Int64(range.location)
        note.endOffset = Int64(range.end)
        note.quotedText = (turn.text as NSString).substring(with: range)
        note.body = body
        note.authorCoderID = ctx.coderID
        note.lastEditedByCoderID = ctx.coderID
        note.lastEditedAt = Date()
        try ctx.save()
        return note
    }

    public func edit(_ note: Note, body: String) throws {
        note.body = body
        note.lastEditedByCoderID = ctx.coderID
        note.lastEditedAt = Date()
        try ctx.save()
    }

    public func remove(_ note: Note) throws {
        ctx.context.delete(note)
        try ctx.save()
    }

    /// Codes applied (by anyone) to text overlapping the note's range.
    public static func codes(on note: Note) -> Set<Code> {
        guard let turn = note.turn else { return [] }
        return Set(
            turn.codings.filter { NSIntersectionRange($0.range, note.range).length > 0 }.compactMap(\.code))
    }
}
