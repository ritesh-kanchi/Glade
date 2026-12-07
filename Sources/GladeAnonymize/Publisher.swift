import CoreData
import Foundation
import GladeStore

public enum PublishError: Error, LocalizedError, Equatable {
    case notConfirmed
    case blocked([PublishCheck.Leak])

    public var errorDescription: String? {
        switch self {
        case .notConfirmed: "Confirm the review before publishing."
        case .blocked(let leaks):
            "Original identifying text still appears \(leaks.count) time\(leaks.count == 1 ? "" : "s"). Flag it before publishing."
        }
    }
}

/// The only path from raw to synced data (G3, G4, G5). Runs the publish-time
/// check, then creates `Transcript` and `SpeakerTurn` records with the
/// anonymized text and generated labels, and stores the raw transcript and
/// placeholder list in the local store, linked by transcript ID.
@MainActor
public struct Publisher {
    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    /// A recording already copied into the raw-media folder by audio import.
    public struct Media: Sendable {
        public var relativePath: String
        public var duration: Double
        public init(relativePath: String, duration: Double) {
            self.relativePath = relativePath
            self.duration = duration
        }
    }

    @discardableResult
    public func publish(_ session: AnonymizationSession, into project: Project, media: Media? = nil) throws -> Transcript {
        guard session.state == .confirmed else { throw PublishError.notConfirmed }
        let result = session.result
        let leaks = PublishCheck.findLeaks(in: result, title: session.title)
        guard leaks.isEmpty else { throw PublishError.blocked(leaks) }

        do {
            return try insertAndSave(session, result: result, into: project, media: media)
        } catch {
            // Nothing was saved: discard the inserted records, so a retry does
            // not publish the transcript twice and a later unrelated save does
            // not commit one the uploader was told had failed.
            ctx.context.rollback()
            throw error
        }
    }

    private func insertAndSave(
        _ session: AnonymizationSession, result: AnonymizationResult, into project: Project, media: Media?
    ) throws -> Transcript {
        let c = ctx.controller
        let moc = ctx.context
        let transcript = c.insertCloud(Transcript.self, project: project, in: moc)
        let transcriptID = UUID()
        transcript.id = transcriptID
        transcript.title = session.title
        transcript.confirmedAt = Date()
        transcript.confirmedByCoderID = ctx.coderID
        transcript.project = project
        for t in result.turns {
            let turn = c.insertCloud(SpeakerTurn.self, project: project, in: moc)
            turn.index = Int64(t.index)
            turn.speakerRole = t.role
            turn.speakerLabel = t.speakerLabel
            turn.text = t.text
            turn.startTime = t.startTime
            turn.endTime = t.endTime
            turn.transcript = transcript
        }

        // Local only: never attached to iCloud.
        let raw = c.insertLocal(RawTranscript.self, in: moc)
        raw.transcriptID = transcriptID
        raw.turnsJSON = try JSONEncoder().encode(session.raw)
        if let media {
            let m = c.insertLocal(RawMedia.self, in: moc)
            m.transcriptID = transcriptID
            m.relativePath = media.relativePath
            m.duration = media.duration
        }
        for e in result.entries {
            let p = c.insertLocal(PlaceholderEntry.self, in: moc)
            p.transcriptID = transcriptID
            p.placeholder = e.placeholder
            p.category = e.category
            p.originalText = e.originalText
        }
        try ctx.save()
        return transcript
    }
}
