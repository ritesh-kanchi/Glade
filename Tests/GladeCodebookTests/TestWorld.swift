import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport

/// A small in-memory project: one transcript with the given turn texts.
@MainActor
final class TestWorld {
    let controller: PersistenceController
    let project: Project
    let transcript: GladeStore.Transcript
    let turns: [SpeakerTurn]
    var ctx: NSManagedObjectContext { controller.viewContext }

    init(turns texts: [String] = TestWorld.defaultTurns) throws {
        controller = TestStores.make()
        let ctx = controller.viewContext
        project = controller.insertCloud(Project.self, project: nil, in: ctx)
        project.name = "Test"
        transcript = controller.insertCloud(GladeStore.Transcript.self, project: project, in: ctx)
        transcript.project = project
        transcript.title = "Interview"
        var made: [SpeakerTurn] = []
        for (i, text) in texts.enumerated() {
            let t = controller.insertCloud(SpeakerTurn.self, project: project, in: ctx)
            t.index = Int64(i)
            t.text = text
            t.speakerLabel = i % 2 == 0 ? "Interviewer" : "Participant 1"
            t.transcript = transcript
            made.append(t)
        }
        turns = made
        try ctx.save()
    }

    static let defaultTurns = [
        "The quick brown fox jumps over the lazy dog.",
        "We export the data to a spreadsheet because the tool times out on large files.",
        "The policy says no outside software, so we email files to ourselves.",
    ]

    func edit(_ coder: String) -> EditContext {
        EditContext(controller: controller, context: ctx, coderID: coder)
    }

    func code(_ name: String, definition: String = "", revision: Int64 = 0) throws -> Code {
        let c = try RedefinitionService(edit("coder-a")).createCode(name: name, definition: definition, in: project)
        c.definitionRevision = revision
        try ctx.save()
        return c
    }

    @discardableResult
    func coding(_ code: Code, by coder: String, turn: Int = 0, _ location: Int, _ length: Int) throws -> Coding {
        try CodingEditor(edit(coder)).create(
            code: code, turn: turns[turn], range: NSRange(location: location, length: length))
    }

    /// Range of the first occurrence of `s` in turn `turn`.
    func range(_ s: String, turn: Int = 0) -> NSRange {
        let r = (turns[turn].text as NSString).range(of: s)
        precondition(r.location != NSNotFound)
        return r
    }

    func text(_ c: Coding) -> String { (c.turn!.text as NSString).substring(with: c.range) }

    var allCodings: [Coding] { ctx.fetchAll(Coding.self) }
}
