import CoreData
import Foundation
import GladeStore

/// The fixture JSON format (frozen at the end of Phase 0).
public struct FixtureProject: Codable, Sendable {
    public struct ProjectInfo: Codable, Sendable {
        public var name: String
        public var modelPolicy: String
    }
    public struct CodeInfo: Codable, Sendable {
        public var id: UUID
        public var name: String
        public var definition: String
        public var definitionRevision: Int64
    }
    public struct ChangeInfo: Codable, Sendable {
        public var id: UUID
        public var kind: String
        public var codeID: UUID
        public var revision: Int64
        public var oldDefinition: String
        public var newDefinition: String
        public var authorCoderID: String
    }
    public struct TurnInfo: Codable, Sendable {
        public var id: UUID
        public var index: Int64
        public var speakerRole: String
        public var speakerLabel: String
        public var text: String
    }
    public struct TranscriptInfo: Codable, Sendable {
        public var id: UUID
        public var title: String
        public var turns: [TurnInfo]
    }
    public struct CodingInfo: Codable, Sendable {
        public var id: UUID
        public var turnID: UUID
        public var codeID: UUID
        public var coderID: String
        public var startOffset: Int64
        public var endOffset: Int64
        public var seenRevision: Int64
    }
    public struct NoteInfo: Codable, Sendable {
        public var id: UUID
        public var turnID: UUID
        public var startOffset: Int64
        public var endOffset: Int64
        public var body: String
        public var authorCoderID: String
    }

    public var project: ProjectInfo
    public var codes: [CodeInfo]
    public var changes: [ChangeInfo]?
    public var transcripts: [TranscriptInfo]
    public var codings: [CodingInfo]
    public var notes: [NoteInfo]?
}

public enum FixturePaths {
    /// The repository root (two levels above Sources/GladeTestSupport).
    public static var repositoryRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }
    public static var fixtures: URL { repositoryRoot.appending(path: "Fixtures") }
    public static var sampleProject: URL { fixtures.appending(path: "projects/sample-project.json") }
    public static var plantedIdentifiers: URL { fixtures.appending(path: "anonymizer/planted-identifiers.json") }
    public static var sensitiveExcerpts: URL { fixtures.appending(path: "sensitive-excerpts.json") }
    public static var sampleInterview: URL { fixtures.appending(path: "transcripts/sample-interview.txt") }
}

/// Loads a fixture project into a store. Shared by unit tests and the harness.
public enum FixtureLoader {
    @discardableResult
    public static func load(
        _ url: URL, into controller: PersistenceController, context: NSManagedObjectContext? = nil
    ) throws -> Project {
        let data = try Data(contentsOf: url)
        let fixture = try JSONDecoder().decode(FixtureProject.self, from: data)
        return try load(fixture, into: controller, context: context ?? controller.viewContext)
    }

    @discardableResult
    public static func load(
        _ f: FixtureProject, into controller: PersistenceController, context ctx: NSManagedObjectContext
    ) throws -> Project {
        let project = controller.insertCloud(Project.self, project: nil, in: ctx)
        project.name = f.project.name
        project.modelPolicy = ModelPolicy(rawValue: f.project.modelPolicy) ?? .onDeviceOnly

        var codes: [UUID: Code] = [:]
        for c in f.codes {
            let code = controller.insertCloud(Code.self, project: project, in: ctx)
            code.id = c.id
            code.name = c.name
            code.definition = c.definition
            code.definitionRevision = c.definitionRevision
            code.createdByCoderID = "coder-a"
            code.project = project
            codes[c.id] = code
        }
        for ch in f.changes ?? [] {
            let change = controller.insertCloud(CodebookChange.self, project: project, in: ctx)
            change.id = ch.id
            change.kind = CodebookChangeKind(rawValue: ch.kind) ?? .redefine
            change.codeID = ch.codeID
            change.revision = ch.revision
            change.oldDefinition = ch.oldDefinition
            change.newDefinition = ch.newDefinition
            change.authorCoderID = ch.authorCoderID
            change.project = project
        }
        var turns: [UUID: SpeakerTurn] = [:]
        for t in f.transcripts {
            let transcript = controller.insertCloud(Transcript.self, project: project, in: ctx)
            transcript.id = t.id
            transcript.title = t.title
            transcript.confirmedAt = Date()
            transcript.confirmedByCoderID = "coder-a"
            transcript.project = project
            for ti in t.turns {
                let turn = controller.insertCloud(SpeakerTurn.self, project: project, in: ctx)
                turn.id = ti.id
                turn.index = ti.index
                turn.speakerRole = SpeakerRole(rawValue: ti.speakerRole) ?? .other
                turn.speakerLabel = ti.speakerLabel
                turn.text = ti.text
                turn.transcript = transcript
                turns[ti.id] = turn
            }
        }
        for c in f.codings {
            guard let turn = turns[c.turnID], let code = codes[c.codeID] else { continue }
            let coding = controller.insertCloud(Coding.self, project: project, in: ctx)
            coding.id = c.id
            coding.turn = turn
            coding.code = code
            coding.coderID = c.coderID
            coding.lastEditedByCoderID = c.coderID
            coding.startOffset = c.startOffset
            coding.endOffset = c.endOffset
            coding.seenRevision = c.seenRevision
            coding.quotedText = substring(turn.text, c.startOffset, c.endOffset)
        }
        for n in f.notes ?? [] {
            guard let turn = turns[n.turnID] else { continue }
            let note = controller.insertCloud(Note.self, project: project, in: ctx)
            note.id = n.id
            note.turn = turn
            note.startOffset = n.startOffset
            note.endOffset = n.endOffset
            note.body = n.body
            note.authorCoderID = n.authorCoderID
            note.lastEditedByCoderID = n.authorCoderID
            note.quotedText = substring(turn.text, n.startOffset, n.endOffset)
        }
        try ctx.save()
        return project
    }

    static func substring(_ s: String, _ start: Int64, _ end: Int64) -> String {
        let ns = s as NSString
        let r = NSIntersectionRange(
            NSRange(location: Int(start), length: Int(end - start)), NSRange(location: 0, length: ns.length))
        return ns.substring(with: r)
    }
}
