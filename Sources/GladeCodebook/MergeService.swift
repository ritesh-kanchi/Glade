import CoreData
import Foundation
import GladeStore

public enum MergeError: Error, Equatable, LocalizedError {
    case targetIsSource
    case cycle
    case targetMerged
    case noSources
    case notAMerge
    case alreadyUndone
    case undoBlocked(String)

    public var errorDescription: String? {
        switch self {
        case .targetIsSource: "A code cannot be merged into itself."
        case .cycle: "This merge would form a cycle: the target was merged into one of the sources."
        case .targetMerged: "The target code was itself merged into another code."
        case .noSources: "Choose at least one code to merge."
        case .notAMerge: "This change is not a merge."
        case .alreadyUndone: "This merge was already undone."
        case .undoBlocked(let why): "Undo is not possible: \(why)"
        }
    }
}

/// The stored undo payload for a merge.
public struct MergeUndoPayload: Codable, Equatable, Sendable {
    public struct Relabeled: Codable, Equatable, Sendable {
        public var codingID: UUID
        public var fromCodeID: UUID
        public var fromSeenRevision: Int64
        public var editedAt: Date
    }
    public struct Deleted: Codable, Equatable, Sendable {
        public var codingID: UUID
        public var turnID: UUID
        public var codeID: UUID
        public var coderID: String
        public var startOffset: Int64
        public var endOffset: Int64
        public var quotedText: String
        public var createdAt: Date
        public var seenRevision: Int64
        public var turnTextRevision: Int64
    }
    public var sourceCodeIDs: [UUID]
    public var relabeled: [Relabeled]
    public var deleted: [Deleted]
}

/// Direct merge (G10): relabels every affected coding in one save, with no model
/// call and no review queue.
public struct MergeService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    /// Follows `mergedIntoCodeID` to the end of the chain (at most 50 links).
    public static func chainEnd(of code: Code, in project: Project) -> Code {
        var cur = code
        var seen: Set<UUID> = []
        for _ in 0..<50 {
            guard let next = project.code(id: cur.mergedIntoCodeID), let id = cur.id, !seen.contains(id) else { break }
            seen.insert(id)
            cur = next
        }
        return cur
    }

    @discardableResult
    public func merge(_ sources: [Code], into target: Code) throws -> CodebookChange {
        guard !sources.isEmpty else { throw MergeError.noSources }
        guard let project = target.project, let targetID = target.id else { throw MergeError.noSources }
        let sourceIDs = Set(sources.compactMap(\.id))
        if sourceIDs.contains(targetID) { throw MergeError.targetIsSource }
        // Refuse if the target was merged (directly or through a chain) into a source.
        var cur = target
        for _ in 0..<50 {
            guard let next = project.code(id: cur.mergedIntoCodeID) else { break }
            if let nid = next.id, sourceIDs.contains(nid) { throw MergeError.cycle }
            cur = next
        }
        if target.isMerged { throw MergeError.targetMerged }

        let now = Date()
        var payload = MergeUndoPayload(sourceCodeIDs: sources.compactMap(\.id), relabeled: [], deleted: [])
        // Existing (coder, turn, range) keys already carrying the target.
        var keys = Set(target.codings.map { Self.key($0) })

        let affected = sources.flatMap { $0.codings }.sorted {
            ($0.createdAt ?? .distantPast, $0.id?.uuidString ?? "") < ($1.createdAt ?? .distantPast, $1.id?.uuidString ?? "")
        }
        for coding in affected {
            guard let fromID = coding.code?.id, let codingID = coding.id else { continue }
            let k = Self.key(coding)
            if keys.contains(k) {
                payload.deleted.append(
                    .init(
                        codingID: codingID, turnID: coding.turn?.id ?? UUID(), codeID: fromID,
                        coderID: coding.coderID, startOffset: coding.startOffset, endOffset: coding.endOffset,
                        quotedText: coding.quotedText, createdAt: coding.createdAt ?? now,
                        seenRevision: coding.seenRevision, turnTextRevision: coding.turn?.textRevision ?? 0))
                ctx.context.delete(coding)
            } else {
                keys.insert(k)
                payload.relabeled.append(
                    .init(codingID: codingID, fromCodeID: fromID, fromSeenRevision: coding.seenRevision, editedAt: now))
                coding.code = target
                coding.seenRevision = target.definitionRevision
                coding.lastEditedAt = now
                coding.lastEditedByCoderID = ctx.coderID
            }
        }
        for s in sources { s.mergedIntoCodeID = targetID }

        let change = ctx.controller.insertCloud(CodebookChange.self, project: project, in: ctx.context)
        change.kind = .merge
        change.codeID = targetID
        change.revision = target.definitionRevision
        change.authorCoderID = ctx.coderID
        change.createdAt = now
        change.undoPayload = try JSONEncoder().encode(payload)
        change.project = project
        try ctx.save()
        return change
    }

    /// Restores the codings this merge changed or removed, as they were at merge
    /// time. Refused if any of them has since been edited or removed.
    public func undo(_ change: CodebookChange) throws {
        guard change.kind == .merge, let data = change.undoPayload, let project = change.project else {
            throw MergeError.notAMerge
        }
        guard !change.undone else { throw MergeError.alreadyUndone }
        let payload = try JSONDecoder().decode(MergeUndoPayload.self, from: data)
        let ctxt = ctx.context

        // Verify first; change nothing unless every item can be restored.
        var relabeledCodings: [(Coding, Code, MergeUndoPayload.Relabeled)] = []
        for r in payload.relabeled {
            guard let coding = ctxt.fetchByID(Coding.self, r.codingID) else {
                throw MergeError.undoBlocked("a merged coding has since been removed.")
            }
            guard coding.code?.id == change.codeID,
                let edited = coding.lastEditedAt, abs(edited.timeIntervalSince(r.editedAt)) < 0.01
            else {
                throw MergeError.undoBlocked("a merged coding has since been edited.")
            }
            guard let from = project.code(id: r.fromCodeID) else {
                throw MergeError.undoBlocked("an original code no longer exists.")
            }
            relabeledCodings.append((coding, from, r))
        }
        var restores: [(SpeakerTurn, Code, MergeUndoPayload.Deleted)] = []
        for d in payload.deleted {
            guard let turn = ctxt.fetchByID(SpeakerTurn.self, d.turnID), let code = project.code(id: d.codeID) else {
                throw MergeError.undoBlocked("a speaker turn or code no longer exists.")
            }
            guard turn.textRevision == d.turnTextRevision else {
                throw MergeError.undoBlocked("the text of a speaker turn has since been edited.")
            }
            restores.append((turn, code, d))
        }

        for (coding, from, r) in relabeledCodings {
            coding.code = from
            coding.seenRevision = r.fromSeenRevision
            coding.lastEditedAt = Date()
            coding.lastEditedByCoderID = ctx.coderID
        }
        for (turn, code, d) in restores {
            let c = ctx.controller.insertCloud(Coding.self, project: project, in: ctxt)
            c.id = d.codingID
            c.turn = turn
            c.code = code
            c.coderID = d.coderID
            c.lastEditedByCoderID = ctx.coderID
            c.startOffset = d.startOffset
            c.endOffset = d.endOffset
            c.quotedText = d.quotedText
            c.createdAt = d.createdAt
            c.seenRevision = d.seenRevision
        }
        for id in payload.sourceCodeIDs { project.code(id: id)?.mergedIntoCodeID = nil }
        change.undone = true
        try ctx.save()
    }

    struct Key: Hashable {
        let coder: String
        let turn: NSManagedObjectID?
        let start: Int64
        let end: Int64
    }

    static func key(_ c: Coding) -> Key {
        Key(coder: c.coderID, turn: c.turn?.objectID, start: c.startOffset, end: c.endOffset)
    }
}

/// When a coding of a merged code arrives from iCloud (for example from an
/// offline coder), relabel it to the end of the merge chain. Duplicates that
/// result are removed deterministically (lowest ID kept), so every device
/// reaches the same state.
public struct MergedCodeRemapper {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    @discardableResult
    public func remap(_ codings: some Sequence<Coding>) throws -> Int {
        var count = 0
        for coding in codings where !coding.isDeleted {
            guard let code = coding.code, code.isMerged, let project = code.project else { continue }
            let end = MergeService.chainEnd(of: code, in: project)
            guard end != code else { continue }
            coding.code = end
            coding.seenRevision = end.definitionRevision
            count += 1
            // Remove a duplicate (same coder, turn, range, code), keeping the lowest ID.
            let dupes = end.codings.filter {
                $0 != coding && MergeService.key($0) == MergeService.key(coding)
            }
            for d in dupes {
                let loser = (d.id?.uuidString ?? "") > (coding.id?.uuidString ?? "") ? d : coding
                ctx.context.delete(loser)
            }
        }
        try ctx.save()
        return count
    }

    /// Remaps every coding of a merged code in the project.
    @discardableResult
    public func remapAll(in project: Project) throws -> Int {
        try remap(project.codes.filter(\.isMerged).flatMap(\.codings))
    }
}
