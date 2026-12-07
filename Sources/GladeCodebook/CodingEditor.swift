import CoreData
import Foundation
import GladeStore

public enum CodingError: Error, Equatable, LocalizedError {
    case emptyRange
    case outOfBounds
    case missingTurn
    case duplicate
    case differentTurn
    case textChanged
    case alreadyPresent
    case codeMerged

    public var errorDescription: String? {
        switch self {
        case .codeMerged: "Can’t undo: that code was merged into another."
        case .textChanged: "Can’t undo: the text changed."
        case .alreadyPresent: "Can’t undo: this coding is already there."
        case .differentTurn: "Select text in the same speaker turn as the original excerpt."
        case .emptyRange: "Select some text first."
        case .outOfBounds: "The selection is outside this speaker turn."
        case .missingTurn: "This coding has no speaker turn."
        case .duplicate: "You already applied this code to exactly this text."
        }
    }
}

/// Creates, edits, and removes codings (G6). Any coder can edit or remove any
/// coding; removing another coder's coding writes a `CodingRemoval`.
public struct CodingEditor {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    /// Creates a coding of `code` on `range` of `turn`, owned by the current coder.
    /// The new coding has `seenRevision` equal to the code's current revision.
    @discardableResult
    public func create(code: Code, turn: SpeakerTurn, range: NSRange, save: Bool = true) throws -> Coding {
        let length = (turn.text as NSString).length
        guard range.length > 0 else { throw CodingError.emptyRange }
        guard range.location >= 0, range.end <= length else { throw CodingError.outOfBounds }
        if turn.codings.contains(where: {
            $0.coderID == ctx.coderID && $0.code == code && $0.range == range
        }) {
            throw CodingError.duplicate
        }
        guard let project = turn.transcript?.project else { throw CodingError.missingTurn }
        let coding = ctx.controller.insertCloud(Coding.self, project: project, in: ctx.context)
        coding.turn = turn
        coding.code = code
        coding.coderID = ctx.coderID
        coding.lastEditedByCoderID = ctx.coderID
        coding.lastEditedAt = Date()
        coding.startOffset = Int64(range.location)
        coding.endOffset = Int64(range.end)
        coding.quotedText = (turn.text as NSString).substring(with: range)
        coding.seenRevision = code.definitionRevision
        if save { try ctx.save() }
        return coding
    }

    /// Adds `code` to an existing excerpt: a new coding with exactly that turn
    /// and range, owned by the current coder.
    @discardableResult
    public func addCode(_ code: Code, toExcerptOf existing: Coding) throws -> Coding {
        guard let turn = existing.turn else { throw CodingError.missingTurn }
        return try create(code: code, turn: turn, range: existing.range)
    }

    @discardableResult
    public func addCode(_ code: Code, toExcerptOf note: Note) throws -> Coding {
        guard let turn = note.turn else { throw CodingError.missingTurn }
        return try create(code: code, turn: turn, range: note.range)
    }

    /// Changes a coding's code. The coding is then current with the new code's definition.
    ///
    /// If its coder already has `code` on exactly this text, the coding is
    /// removed instead: the excerpt ends up carrying `code` once, which is the
    /// uniqueness `create` enforces with `.duplicate`.
    public func changeCode(_ coding: Coding, to code: Code, save: Bool = true) throws {
        if coding.code != code, let turn = coding.turn,
            turn.codings.contains(where: {
                $0 != coding && !$0.isDeleted && $0.coderID == coding.coderID && $0.code == code
                    && $0.range == coding.range
            })
        {
            try remove(coding, save: save)
            return
        }
        coding.code = code
        coding.seenRevision = code.definitionRevision
        touch(coding)
        removeSuggestions(coding)
        if save { try ctx.save() }
    }

    /// Changes a coding's range within its turn.
    public func changeRange(_ coding: Coding, to range: NSRange) throws {
        guard let turn = coding.turn else { throw CodingError.missingTurn }
        let length = (turn.text as NSString).length
        guard range.length > 0 else { throw CodingError.emptyRange }
        guard range.location >= 0, range.end <= length else { throw CodingError.outOfBounds }
        coding.startOffset = Int64(range.location)
        coding.endOffset = Int64(range.end)
        coding.quotedText = (turn.text as NSString).substring(with: range)
        coding.needsReanchor = false
        touch(coding)
        try ctx.save()
    }

    /// Removes a coding. If the remover is not its creator, a `CodingRemoval`
    /// (ids and offsets, no text) lets the creator see it.
    public func remove(_ coding: Coding, save: Bool = true) throws {
        if coding.coderID != ctx.coderID, let project = coding.turn?.transcript?.project {
            let r = ctx.controller.insertCloud(CodingRemoval.self, project: project, in: ctx.context)
            r.codingID = coding.id
            r.codeID = coding.code?.id
            r.turnID = coding.turn?.id
            r.startOffset = coding.startOffset
            r.endOffset = coding.endOffset
            r.creatorCoderID = coding.coderID
            r.removedByCoderID = ctx.coderID
            r.removedAt = Date()
            r.project = project
        }
        ctx.context.delete(coding)
        if save { try ctx.save() }
    }

    /// Re-creates a removed coding from `snapshot`, with its original id and
    /// coder, and deletes the `CodingRemoval` that removing it wrote. The quote
    /// comes from the turn's current text, never from the snapshot: if that
    /// text no longer matches, the restore is refused, so undo can't write
    /// back text that was edited out of the shared transcript.
    @discardableResult
    public func restore(_ snapshot: CodingSnapshot, save: Bool = true) throws -> Coding {
        let ctx = self.ctx.context
        guard let turn = ctx.fetchByID(SpeakerTurn.self, snapshot.turnID), !turn.isDeleted,
            let code = ctx.fetchByID(Code.self, snapshot.codeID), !code.isDeleted,
            let project = turn.transcript?.project
        else { throw CodingError.missingTurn }
        // Merged away since: the coding would hang off a hidden code.
        guard !code.isMerged else { throw CodingError.codeMerged }
        let range = NSRange(location: Int(snapshot.startOffset), length: Int(snapshot.endOffset - snapshot.startOffset))
        // Already back, under its own id or as the same code on the same text
        // by the same coder (re-applied in another window or on another device).
        if let existing = ctx.fetchByID(Coding.self, snapshot.id), !existing.isDeleted {
            throw CodingError.alreadyPresent
        }
        if turn.codings.contains(where: {
            !$0.isDeleted && $0.coderID == snapshot.coderID && $0.code == code && $0.range == range
        }) {
            throw CodingError.alreadyPresent
        }
        let text = turn.text as NSString
        guard range.length > 0, range.location >= 0, range.end <= text.length else { throw CodingError.outOfBounds }
        let live = text.substring(with: range)
        guard live == snapshot.quotedText else { throw CodingError.textChanged }

        let coding = self.ctx.controller.insertCloud(Coding.self, project: project, in: ctx)
        coding.id = snapshot.id
        coding.turn = turn
        coding.code = code
        coding.coderID = snapshot.coderID
        coding.startOffset = snapshot.startOffset
        coding.endOffset = snapshot.endOffset
        coding.quotedText = live
        coding.seenRevision = snapshot.seenRevision
        if let created = snapshot.createdAt { coding.createdAt = created }
        touch(coding)
        for r in project.removals where r.codingID == snapshot.id { ctx.delete(r) }
        if save { try self.ctx.save() }
        return coding
    }

    /// Marks a coding reviewed against its code's current definition.
    public func markReviewed(_ coding: Coding, save: Bool = true) throws {
        coding.seenRevision = coding.code?.definitionRevision ?? coding.seenRevision
        removeSuggestions(coding)
        if save { try ctx.save() }
    }

    func touch(_ coding: Coding) {
        coding.lastEditedByCoderID = ctx.coderID
        coding.lastEditedAt = Date()
    }

    /// Deletes a coding's assistant suggestions so no reason text outlives the decision.
    func removeSuggestions(_ coding: Coding) {
        for p in coding.suggestions { ctx.context.delete(p) }
    }
}

/// What undo needs to re-create a removed coding: ids and offsets, plus the
/// quote only to check that the text is unchanged.
public struct CodingSnapshot: Equatable, Sendable {
    public let id: UUID
    public let codeID: UUID
    public let turnID: UUID
    public let startOffset: Int64
    public let endOffset: Int64
    public let quotedText: String
    public let coderID: String
    public let seenRevision: Int64
    public let createdAt: Date?

    public init?(_ coding: Coding) {
        guard let id = coding.id, let codeID = coding.code?.id, let turnID = coding.turn?.id else { return nil }
        self.id = id
        self.codeID = codeID
        self.turnID = turnID
        startOffset = coding.startOffset
        endOffset = coding.endOffset
        quotedText = coding.quotedText
        coderID = coding.coderID
        seenRevision = coding.seenRevision
        createdAt = coding.createdAt
    }
}

extension SpeakerTurn {
    /// A coder's codings that already cover all of `range` (the same excerpt
    /// or a longer one). Their codes count as "already on this text", so code
    /// pickers and suggestions leave them out.
    public func codings(by coderID: String, covering range: NSRange) -> [Coding] {
        codings.filter {
            !$0.isDeleted && $0.code != nil && $0.coderID == coderID
                && $0.range.location <= range.location && $0.range.end >= range.end
        }
        .sorted { ($0.code?.name ?? "") < ($1.code?.name ?? "") }
    }
}
