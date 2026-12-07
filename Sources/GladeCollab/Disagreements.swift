import CoreData
import Foundation
import GladeCodebook
import GladeStore

/// One place where two coders coded overlapping text in the same speaker turn
/// with different sets of codes (G9).
public struct Disagreement: Identifiable {
    public struct Side {
        public let coderID: String
        /// The coder's excerpt range.
        public let range: NSRange
        public let codes: Set<Code>
        public let codings: [Coding]
    }

    public let turn: SpeakerTurn
    public let overlap: NSRange
    public let a: Side
    public let b: Side

    public var id: String {
        "\(turn.objectID.uriRepresentation())|\(a.coderID)|\(a.range)|\(b.coderID)|\(b.range)"
    }
    public var allCodes: Set<Code> { a.codes.union(b.codes) }
    public var overlapText: String { (turn.text as NSString).substring(with: overlap) }
}

/// For each speaker turn, for each pair of coders, finds every overlap between
/// one coder's excerpts and the other's; if the two sets of codes differ, it is
/// a disagreement.
public enum DisagreementFinder {
    public static func find(in turn: SpeakerTurn) -> [Disagreement] {
        // excerpts[coder][range] = codings
        var excerpts: [String: [NSRange: [Coding]]] = [:]
        for c in turn.codings where c.code != nil && c.range.length > 0 {
            excerpts[c.coderID, default: [:]][c.range, default: []].append(c)
        }
        let coders = excerpts.keys.sorted()
        var out: [Disagreement] = []
        for i in 0..<coders.count {
            for j in (i + 1)..<max(i + 1, coders.count) {
                let ca = coders[i]
                let cb = coders[j]
                for (ra, codingsA) in excerpts[ca] ?? [:] {
                    for (rb, codingsB) in excerpts[cb] ?? [:] {
                        let ov = NSIntersectionRange(ra, rb)
                        guard ov.length > 0 else { continue }
                        let codesA = Set(codingsA.compactMap(\.code))
                        let codesB = Set(codingsB.compactMap(\.code))
                        guard codesA != codesB else { continue }
                        out.append(
                            Disagreement(
                                turn: turn, overlap: ov,
                                a: .init(coderID: ca, range: ra, codes: codesA, codings: codingsA),
                                b: .init(coderID: cb, range: rb, codes: codesB, codings: codingsB)))
                    }
                }
            }
        }
        return out.sorted { ($0.overlap.location, $0.a.coderID) < ($1.overlap.location, $1.a.coderID) }
    }

    public static func find(in transcript: Transcript) -> [Disagreement] {
        transcript.orderedTurns.flatMap { find(in: $0) }
    }

    public static func find(in project: Project) -> [Disagreement] {
        project.orderedTranscripts.flatMap { find(in: $0) }
    }
}

/// Resolving a disagreement sets every involved coder's codes on their excerpt
/// to the agreed set: codings for codes not agreed are removed (with
/// `CodingRemoval` records), and agreed codes a coder lacks are added as new
/// codings owned by that coder. A `DisagreementResolution` log entry records it.
public struct ResolutionService {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    public func resolve(_ d: Disagreement, agreed: Set<Code>, note: String = "") throws {
        guard let project = d.turn.transcript?.project else { return }
        let editor = CodingEditor(ctx)
        for side in [d.a, d.b] {
            for c in side.codings where !c.isDeleted {
                if let code = c.code, !agreed.contains(code) {
                    // Remove on behalf of the resolver; a CodingRemoval is written
                    // when the resolver is not the creator.
                    try editor.remove(c, save: false)
                }
            }
            // Agreed codes this coder lacks: new codings owned by that coder.
            let owner = CodingEditor(EditContext(controller: ctx.controller, context: ctx.context, coderID: side.coderID))
            for code in agreed where !side.codes.contains(code) {
                let new = try owner.create(code: code, turn: d.turn, range: side.range, save: false)
                new.lastEditedByCoderID = ctx.coderID
            }
        }
        let log = ctx.controller.insertCloud(DisagreementResolution.self, project: project, in: ctx.context)
        log.turnID = d.turn.id
        log.agreedCodeIDs = try JSONEncoder().encode(agreed.compactMap(\.id))
        log.coderIDs = try JSONEncoder().encode([d.a.coderID, d.b.coderID])
        log.resolvedByCoderID = ctx.coderID
        log.resolvedAt = Date()
        log.note = note
        log.project = project
        try ctx.save()
    }
}
