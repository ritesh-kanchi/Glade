import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport
import Testing

@MainActor
@Suite("Redefinition and the review queue")
struct ReviewQueueTests {
    @Test func fixtureQueueHoldsTheCodingsBehindWorkaroundsRevision() throws {
        let controller = TestStores.make()
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        let queue = ReviewQueue(EditContext(controller: controller, context: controller.viewContext, coderID: "coder-b"))
        let items = queue.items(in: project)
        #expect(items.count == 16)
        #expect(items.allSatisfy { $0.code?.name == "Workarounds" && $0.seenRevision < $0.code!.definitionRevision })
        let groups = queue.groups(in: project)
        #expect(groups.map(\.code.name) == ["Workarounds"])
        #expect(groups.first?.items.count == 16)
        #expect(groups.first?.latestChange?.revision == 1)
        // Each item can show the definition at its seenRevision and the current definition.
        let w = try #require(groups.first?.code)
        #expect(RedefinitionService.definition(of: w, atRevision: 0)?.contains("institutional policy") == true)
        #expect(RedefinitionService.definition(of: w, atRevision: 1) == w.definition)
        // No device wrote queue records: the queue is the query.
        #expect(controller.viewContext.fetchAll(Proposal.self).isEmpty)
    }

    @Test func codingUnderAnOldRevisionEntersTheQueueWhenTheRevisionIncrements() throws {
        let w = try TestWorld()
        let code = try w.code("Workarounds", definition: "Ways around limits.")
        let old = try w.coding(code, by: "coder-a", 0, 9)
        #expect(old.seenRevision == 0)
        let queue = ReviewQueue(w.edit("coder-a"))
        #expect(queue.items(in: w.project).isEmpty)

        let change = try #require(
            try RedefinitionService(w.edit("coder-b")).redefine(code, to: "Ways around tool limits only.", clarificationOnly: false))
        #expect(code.definitionRevision == 1)
        #expect(change.kind == .redefine)
        #expect(change.revision == 1)
        #expect(change.oldDefinition == "Ways around limits.")
        #expect(change.newDefinition == "Ways around tool limits only.")
        #expect(change.authorCoderID == "coder-b")
        #expect(queue.items(in: w.project) == [old])

        // A new coding starts at the current revision and is not queued.
        let fresh = try w.coding(code, by: "coder-a", 10, 5)
        #expect(fresh.seenRevision == 1)
        #expect(queue.items(in: w.project) == [old])
    }

    @Test func codingMadeOfflineUnderAnOldDefinitionIsQueuedOnArrival() throws {
        let w = try TestWorld()
        let code = try w.code("Workarounds", revision: 2)
        // Created on a device that still knew revision 1.
        let offline = w.controller.insertCloud(Coding.self, project: w.project, in: w.ctx)
        offline.turn = w.turns[1]
        offline.code = code
        offline.coderID = "coder-offline"
        offline.startOffset = 0
        offline.endOffset = 2
        offline.seenRevision = 1
        try w.ctx.save()
        #expect(ReviewQueue(w.edit("coder-a")).items(in: w.project) == [offline])
    }

    @Test func clarificationOnlyQueuesNothing() throws {
        let w = try TestWorld()
        let code = try w.code("Workarounds", definition: "Ways arround limits.")
        try w.coding(code, by: "coder-a", 0, 9)
        let changesBefore = w.project.changes.count
        let result = try RedefinitionService(w.edit("coder-a")).redefine(code, to: "Ways around limits.", clarificationOnly: true)
        #expect(result == nil)
        #expect(code.definition == "Ways around limits.")
        #expect(code.definitionRevision == 0)
        #expect(w.project.changes.count == changesBefore)
        #expect(ReviewQueue(w.edit("coder-a")).items(in: w.project).isEmpty)
    }

    func queuedWithProposal(_ w: TestWorld, _ code: Code, by coder: String, _ loc: Int) throws -> Coding {
        let c = try w.coding(code, by: coder, loc, 3)
        c.seenRevision = code.definitionRevision - 1
        let p = w.controller.insertCloud(Proposal.self, project: w.project, in: w.ctx)
        p.coding = c
        p.verdict = .stillFits
        p.reason = "Reason text that must not outlive the decision."
        p.forRevision = code.definitionRevision
        try w.ctx.save()
        return c
    }

    @Test func decideKeepChangeRemove() throws {
        let w = try TestWorld()
        let code = try w.code("Workarounds", revision: 1)
        let other = try w.code("Policy friction", revision: 4)
        let keep = try queuedWithProposal(w, code, by: "coder-a", 0)
        let change = try queuedWithProposal(w, code, by: "coder-a", 4)
        let remove = try queuedWithProposal(w, code, by: "coder-a", 10)
        let queue = ReviewQueue(w.edit("coder-b"))
        #expect(queue.items(in: w.project).count == 3)

        try queue.decide(keep, .keep)
        #expect(keep.seenRevision == 1)
        #expect(keep.suggestions.isEmpty)
        #expect(keep.code == code)

        try queue.decide(change, .change(to: other))
        #expect(change.code == other)
        #expect(change.seenRevision == 4)
        #expect(change.suggestions.isEmpty)
        #expect(change.lastEditedByCoderID == "coder-b")

        let removeID = try #require(remove.id)
        try queue.decide(remove, .remove)
        #expect(w.ctx.fetchByID(Coding.self, removeID) == nil)
        // coder-b removed coder-a's coding: a CodingRemoval with no text.
        let removal = try #require(w.project.removals.first)
        #expect(removal.codingID == removeID && removal.creatorCoderID == "coder-a" && removal.removedByCoderID == "coder-b")

        #expect(queue.items(in: w.project).isEmpty)
        #expect(w.ctx.fetchAll(Proposal.self).isEmpty)  // reason text deleted with every decision
    }

    @Test func groupsOfTheCurrentCodersChangesComeFirst() throws {
        let w = try TestWorld()
        let alpha = try w.code("Alpha", definition: "a")
        let zulu = try w.code("Zulu", definition: "z")
        try w.coding(alpha, by: "coder-a", 0, 3)
        try w.coding(zulu, by: "coder-a", 4, 3)
        try RedefinitionService(w.edit("coder-a")).redefine(alpha, to: "a2", clarificationOnly: false)
        try RedefinitionService(w.edit("coder-b")).redefine(zulu, to: "z2", clarificationOnly: false)
        #expect(ReviewQueue(w.edit("coder-b")).groups(in: w.project).map(\.code.name) == ["Zulu", "Alpha"])
        #expect(ReviewQueue(w.edit("coder-a")).groups(in: w.project).map(\.code.name) == ["Alpha", "Zulu"])
        #expect(ReviewQueue(w.edit("coder-c")).groups(in: w.project).map(\.code.name) == ["Alpha", "Zulu"])
    }

    @Test func applySuggestionsMapping() throws {
        let w = try TestWorld()
        let code = try w.code("Workarounds", revision: 1)
        let better = try w.code("Policy friction", revision: 2)
        let merged = try w.code("Old", revision: 0)
        merged.mergedIntoCodeID = better.id

        func proposal(_ c: Coding, _ v: ProposalVerdict, suggested: Code? = nil, forRevision: Int64 = 1) {
            let p = w.controller.insertCloud(Proposal.self, project: w.project, in: w.ctx)
            p.coding = c
            p.verdict = v
            p.suggestedCodeID = suggested?.id
            p.forRevision = forRevision
        }
        func queued(_ loc: Int) throws -> Coding {
            let c = try w.coding(code, by: "coder-a", loc, 2)
            c.seenRevision = 0
            return c
        }
        let still = try queued(0)
        proposal(still, .stillFits)
        let moved = try queued(3)
        proposal(moved, .noLongerFits, suggested: better)
        let noTarget = try queued(6)
        proposal(noTarget, .noLongerFits)
        let declined = try queued(9)
        proposal(declined, .modelDeclined)
        let stale = try queued(12)
        proposal(stale, .stillFits, forRevision: 0)  // for an older revision
        let mergedTarget = try queued(15)
        proposal(mergedTarget, .noLongerFits, suggested: merged)
        let none = try queued(18)
        try w.ctx.save()

        let queue = ReviewQueue(w.edit("coder-a"))
        let group = try #require(queue.groups(in: w.project).first { $0.code == code })
        #expect(group.items.count == 7)
        let decided = try queue.applySuggestions(in: group)
        #expect(decided == 2)
        #expect(still.code == code && !still.isQueued)
        #expect(moved.code == better && !moved.isQueued)
        for c in [noTarget, declined, stale, mergedTarget, none] {
            #expect(c.isQueued)
            #expect(c.code == code)
        }
        #expect(Set(queue.items(in: w.project)) == Set([noTarget, declined, stale, mergedTarget, none]))
    }
}

@MainActor
@Suite("Coding editor and notes")
struct CodingEditorAndNotesTests {
    @Test func addingACodeToAnExistingExcerptCopiesTurnAndRange() throws {
        let w = try TestWorld()
        let first = try w.code("Tool limits", revision: 3)
        let second = try w.code("Data export")
        let excerpt = try w.coding(first, by: "coder-a", turn: 1, 10, 25)
        let added = try CodingEditor(w.edit("coder-b")).addCode(second, toExcerptOf: excerpt)
        #expect(added.turn == excerpt.turn)
        #expect(added.range == excerpt.range)
        #expect(added.coderID == "coder-b")
        #expect(added.code == second)
        #expect(added.quotedText == excerpt.quotedText)
        #expect(added.seenRevision == second.definitionRevision)
        #expect(excerpt.code == first)  // the original coding is untouched
        // The same coder applying the same code to exactly that text is a duplicate.
        #expect(throws: CodingError.duplicate) { try CodingEditor(w.edit("coder-b")).addCode(second, toExcerptOf: excerpt) }
    }

    @Test func addingACodeToANotesExcerpt() throws {
        let w = try TestWorld()
        let code = try w.code("Policy friction")
        let note = try NoteService(w.edit("coder-a")).create(on: w.turns[2], range: w.range("no outside software", turn: 2), body: "hmm")
        let c = try CodingEditor(w.edit("coder-b")).addCode(code, toExcerptOf: note)
        #expect(c.range == note.range && c.turn == note.turn && c.coderID == "coder-b")
        #expect(NoteService.codes(on: note) == [code])
    }

    @Test func createValidatesTheRange() throws {
        let w = try TestWorld()
        let code = try w.code("X")
        let editor = CodingEditor(w.edit("coder-a"))
        #expect(throws: CodingError.emptyRange) { try editor.create(code: code, turn: w.turns[0], range: R(3, 3)) }
        #expect(throws: CodingError.outOfBounds) { try editor.create(code: code, turn: w.turns[0], range: R(40, 400)) }
    }

    @Test func removalByTheCreatorWritesNoRemovalRecord() throws {
        let w = try TestWorld()
        let code = try w.code("X")
        let c = try w.coding(code, by: "coder-a", 0, 3)
        try CodingEditor(w.edit("coder-a")).remove(c)
        #expect(w.project.removals.isEmpty)
    }

    @Test func removalByAnotherCoderWritesARecordWithoutText() throws {
        let w = try TestWorld()
        let code = try w.code("X")
        let c = try w.coding(code, by: "coder-a", 4, 5)
        let id = c.id
        try CodingEditor(w.edit("coder-b")).remove(c)
        let r = try #require(w.project.removals.first)
        #expect(r.codingID == id && r.codeID == code.id && r.turnID == w.turns[0].id)
        #expect(r.startOffset == 4 && r.endOffset == 9)
        #expect(r.creatorCoderID == "coder-a" && r.removedByCoderID == "coder-b")
        #expect(r.removedAt != nil)
        #expect(r.entity.attributesByName.keys.allSatisfy { !$0.lowercased().contains("text") })
    }

    @Test func editsRecordTheLastEditor() throws {
        let w = try TestWorld()
        let code = try w.code("X"), other = try w.code("Y")
        let c = try w.coding(code, by: "coder-a", 0, 3)
        #expect(c.lastEditedByCoderID == "coder-a")
        try CodingEditor(w.edit("coder-b")).changeCode(c, to: other)
        #expect(c.lastEditedByCoderID == "coder-b")
        try CodingEditor(w.edit("coder-c")).changeRange(c, to: R(4, 9))
        #expect(c.lastEditedByCoderID == "coder-c")
        #expect(c.quotedText == "quick")
    }

    @Test func notesSurviveCodingRemoval() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let r = w.range("brown fox")
        let c = try w.coding(code, by: "coder-a", r.location, r.length)
        let note = try NoteService(w.edit("coder-b")).create(on: w.turns[0], range: r, body: "Discuss.")
        #expect(NoteService.codes(on: note) == [code])
        try CodingEditor(w.edit("coder-b")).remove(c)
        let notes = w.ctx.fetchAll(Note.self)
        #expect(notes == [note])
        #expect(note.range == r && note.quotedText == "brown fox" && note.body == "Discuss.")
        #expect(NoteService.codes(on: note).isEmpty)
        // Merging or resolving codes never touches notes either.
        let t = try w.code("T")
        try w.coding(code, by: "coder-a", r.location, r.length)
        try MergeService(w.edit("coder-a")).merge([code], into: t)
        #expect(w.ctx.fetchAll(Note.self) == [note])
    }

    @Test func notesRecordAuthorAndLastEditor() throws {
        let w = try TestWorld()
        let note = try NoteService(w.edit("coder-a")).create(on: w.turns[0], range: R(0, 3), body: "one")
        #expect(note.authorCoderID == "coder-a" && note.lastEditedByCoderID == "coder-a")
        try NoteService(w.edit("coder-b")).edit(note, body: "two")
        #expect(note.authorCoderID == "coder-a" && note.lastEditedByCoderID == "coder-b" && note.body == "two")
        #expect(note.objectID.persistentStore === w.controller.privateStore)
    }
}
