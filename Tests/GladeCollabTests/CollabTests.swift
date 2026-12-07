import CoreData
import Foundation
import GladeCodebook
@testable import GladeCollab
import GladeStore
import GladeTestSupport
import Testing

@MainActor
final class CollabWorld {
    let controller = TestStores.make()
    let project: Project
    let turns: [SpeakerTurn]
    var ctx: NSManagedObjectContext { controller.viewContext }

    init() throws {
        let ctx = controller.viewContext
        project = try ProjectService(EditContext(controller: controller, context: ctx, coderID: "coder-a"))
            .create(name: "Collab")
        let transcript = controller.insertCloud(GladeStore.Transcript.self, project: project, in: ctx)
        transcript.project = project
        transcript.id = UUID()
        var made: [SpeakerTurn] = []
        for (i, text) in [
            "We built our own templates because the licensed package was cut.",
            "The policy bans outside tools, so we work around it quietly.",
        ].enumerated() {
            let t = controller.insertCloud(SpeakerTurn.self, project: project, in: ctx)
            t.index = Int64(i)
            t.text = text
            t.transcript = transcript
            made.append(t)
        }
        turns = made
        try ctx.save()
    }

    func edit(_ coder: String) -> EditContext { EditContext(controller: controller, context: ctx, coderID: coder) }

    func code(_ name: String) throws -> Code {
        try RedefinitionService(edit("coder-a")).createCode(name: name, definition: "\(name) definition", in: project)
    }

    @discardableResult
    func coding(_ code: Code, _ coder: String, _ a: Int, _ b: Int, turn: Int = 0) throws -> Coding {
        try CodingEditor(edit(coder)).create(code: code, turn: turns[turn], range: NSRange(location: a, length: b - a))
    }

    func codes(of coder: String, turn: Int = 0, range: NSRange) -> Set<Code> {
        Set(turns[turn].codings.filter { $0.coderID == coder && $0.range == range }.compactMap(\.code))
    }
}

@MainActor
@Suite("Disagreements")
struct DisagreementTests {
    @Test func differentCodeSetsOnOverlappingTextDisagree() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-a", 0, 10)
        try w.coding(x, "coder-b", 5, 20)
        let found = DisagreementFinder.find(in: w.turns[0])
        #expect(found.count == 1)
        let d = try #require(found.first)
        #expect(d.overlap == NSRange(location: 5, length: 5))
        #expect(Set([d.a.coderID, d.b.coderID]) == ["coder-a", "coder-b"])
        let sideA = d.a.coderID == "coder-a" ? d.a : d.b
        let sideB = d.a.coderID == "coder-a" ? d.b : d.a
        #expect(sideA.codes == [x, y])
        #expect(sideB.codes == [x])
        #expect(d.allCodes == [x, y])
        #expect(d.overlapText == (w.turns[0].text as NSString).substring(with: NSRange(location: 5, length: 5)))
    }

    @Test func sameSetsInAnyOrderAgree() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 3, 12)
        try w.coding(x, "coder-b", 3, 12)
        #expect(DisagreementFinder.find(in: w.turns[0]).isEmpty)
    }

    @Test func nonOverlappingOrSameCoderIsNotADisagreement() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 10, 20)  // touching, not overlapping
        try w.coding(y, "coder-a", 5, 15)  // same coder, different codes
        try w.coding(y, "coder-b", 0, 5, turn: 1)  // other turn
        let found = DisagreementFinder.find(in: w.turns[0])
        // coder-a's Y [5,15) and coder-b's Y [10,20) overlap with the same set.
        #expect(found.isEmpty)
        #expect(DisagreementFinder.find(in: w.project).isEmpty)
    }

    @Test func everyPairOfCodersIsCompared() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 0, 10)
        try w.coding(x, "coder-c", 2, 8)
        let pairs = Set(DisagreementFinder.find(in: w.turns[0]).map { [$0.a.coderID, $0.b.coderID].sorted().joined(separator: "+") })
        #expect(pairs == ["coder-a+coder-b", "coder-b+coder-c"])
    }

    @Test func resolutionMakesBothCodersCodeSetsEqualAndTheDisagreementDisappears() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y"), z = try w.code("Z")
        z.definitionRevision = 2
        let aRange = NSRange(location: 0, length: 10)
        let bRange = NSRange(location: 2, length: 10)
        try w.coding(x, "coder-a", 0, 10)
        let aY = try w.coding(y, "coder-a", 0, 10)
        try w.coding(x, "coder-b", 2, 12)
        try w.coding(z, "coder-b", 2, 12)
        let d = try #require(DisagreementFinder.find(in: w.turns[0]).first)

        let aYID = aY.id
        try ResolutionService(w.edit("coder-c")).resolve(d, agreed: [x, z], note: "Agreed in meeting")

        #expect(w.codes(of: "coder-a", range: aRange) == [x, z])
        #expect(w.codes(of: "coder-b", range: bRange) == [x, z])
        #expect(DisagreementFinder.find(in: w.turns[0]).isEmpty)

        // The added coding is owned by the coder who lacked the code.
        let added = try #require(w.turns[0].codings.first { $0.coderID == "coder-a" && $0.code == z })
        #expect(added.range == aRange)
        #expect(added.lastEditedByCoderID == "coder-c")
        #expect(added.seenRevision == 2)

        // coder-a's Y was removed by coder-c: a CodingRemoval, no text.
        let removal = try #require(w.project.removals.first)
        #expect(w.project.removals.count == 1)
        #expect(removal.codingID == aYID && removal.codeID == y.id)
        #expect(removal.creatorCoderID == "coder-a" && removal.removedByCoderID == "coder-c")
        #expect(removal.startOffset == 0 && removal.endOffset == 10)

        // The log entry.
        let log = try #require(w.project.resolutions.first)
        #expect(log.turnID == w.turns[0].id)
        #expect(log.resolvedByCoderID == "coder-c")
        #expect(log.resolvedAt != nil)
        #expect(log.note == "Agreed in meeting")
        let agreedIDs = try JSONDecoder().decode([UUID].self, from: try #require(log.agreedCodeIDs))
        #expect(Set(agreedIDs) == Set([x.id!, z.id!]))
        let coders = try JSONDecoder().decode([String].self, from: try #require(log.coderIDs))
        #expect(Set(coders) == ["coder-a", "coder-b"])
        #expect(log.objectID.persistentStore === w.controller.privateStore)
    }

    @Test func resolverRemovingTheirOwnCodingWritesNoRemoval() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 0, 10)
        let d = try #require(DisagreementFinder.find(in: w.turns[0]).first)
        try ResolutionService(w.edit("coder-a")).resolve(d, agreed: [y])
        let r = NSRange(location: 0, length: 10)
        #expect(w.codes(of: "coder-a", range: r) == [y])
        #expect(w.codes(of: "coder-b", range: r) == [y])
        #expect(w.project.removals.isEmpty)  // coder-a removed only their own X
        #expect(DisagreementFinder.find(in: w.turns[0]).isEmpty)
    }

    @Test func resolvingOnePairAlsoSettlesAThirdCoderWhoMatches() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 0, 10)
        try w.coding(x, "coder-c", 0, 10)
        let d = try #require(DisagreementFinder.find(in: w.turns[0]).first {
            Set([$0.a.coderID, $0.b.coderID]) == ["coder-a", "coder-b"]
        })
        try ResolutionService(w.edit("coder-a")).resolve(d, agreed: [x])
        #expect(DisagreementFinder.find(in: w.turns[0]).isEmpty)
        #expect(w.project.removals.count == 1)  // coder-b's Y, removed by coder-a
    }

    @Test func notesAreUntouchedByResolution() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        try w.coding(x, "coder-a", 0, 10)
        try w.coding(y, "coder-b", 0, 10)
        let note = try NoteService(w.edit("coder-b")).create(on: w.turns[0], range: NSRange(location: 0, length: 10), body: "n")
        let d = try #require(DisagreementFinder.find(in: w.turns[0]).first)
        try ResolutionService(w.edit("coder-a")).resolve(d, agreed: [])
        #expect(w.turns[0].codings.isEmpty)
        #expect(w.ctx.fetchAll(Note.self) == [note])
    }
}

@MainActor
@Suite("Notices")
struct NoticeFeedTests {
    func defaults() -> UserDefaults {
        let name = "glade-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func queuedByOthersListsOnlyMyCodingsQueuedForSomeoneElsesChange() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        let mineX = try w.coding(x, "coder-a", 0, 5)
        try w.coding(y, "coder-a", 6, 10)
        try w.coding(x, "coder-b", 0, 5)
        try RedefinitionService(w.edit("coder-b")).redefine(x, to: "narrower", clarificationOnly: false)
        try RedefinitionService(w.edit("coder-a")).redefine(y, to: "mine", clarificationOnly: false)
        let n = NoticeFeed(w.edit("coder-a"), defaults: defaults()).notices(for: w.project)
        #expect(n.queuedByOthers == [mineX])
        let nb = NoticeFeed(w.edit("coder-b"), defaults: defaults()).notices(for: w.project)
        #expect(nb.queuedByOthers.isEmpty)  // coder-b's X is queued for coder-b's own change
    }

    @Test func removalsOfMyCodingsBySomeoneElse() throws {
        let w = try CollabWorld()
        let x = try w.code("X")
        let mine = try w.coding(x, "coder-a", 0, 5)
        let own = try w.coding(x, "coder-a", 6, 10)
        try CodingEditor(w.edit("coder-b")).remove(mine)
        try CodingEditor(w.edit("coder-a")).remove(own)
        let n = NoticeFeed(w.edit("coder-a"), defaults: defaults()).notices(for: w.project)
        #expect(n.removals.count == 1)
        #expect(n.removals.first?.removedByCoderID == "coder-b")
        #expect(NoticeFeed(w.edit("coder-b"), defaults: defaults()).notices(for: w.project).removals.isEmpty)
    }

    @Test func editsBySomeoneElseSinceTheTabWasOpened() throws {
        let w = try CollabWorld()
        let x = try w.code("X"), y = try w.code("Y")
        let c = try w.coding(x, "coder-a", 0, 5)
        let d = defaults()
        let feed = NoticeFeed(w.edit("coder-a"), defaults: d)
        #expect(feed.notices(for: w.project).editedByOthers.isEmpty)  // own edit
        try CodingEditor(w.edit("coder-b")).changeCode(c, to: y)
        #expect(feed.notices(for: w.project).editedByOthers == [c])
        feed.markOpened(w.project, at: Date().addingTimeInterval(1))
        #expect(feed.notices(for: w.project).editedByOthers.isEmpty)
    }

    @Test func needsAttentionListsMyCodingsAndNotes() throws {
        let w = try CollabWorld()
        let x = try w.code("X")
        let mine = try w.coding(x, "coder-a", 0, 5)
        let theirs = try w.coding(x, "coder-b", 6, 10)
        let myNote = try NoteService(w.edit("coder-a")).create(on: w.turns[0], range: NSRange(location: 0, length: 4), body: "n")
        mine.needsReanchor = true
        theirs.needsReanchor = true
        myNote.needsReanchor = true
        try w.ctx.save()
        let n = NoticeFeed(w.edit("coder-a"), defaults: defaults()).notices(for: w.project)
        #expect(n.needsAttentionCodings == [mine])
        #expect(n.needsAttentionNotes == [myNote])
        #expect(n.count == 2)
    }
}

@MainActor
@Suite("Projects")
struct ProjectServiceTests {
    @Test func createListRenameDelete() throws {
        let w = try CollabWorld()
        let svc = ProjectService(w.edit("coder-a"))
        #expect(w.project.objectID.persistentStore === w.controller.privateStore)
        #expect(w.project.modelPolicy == .onDeviceOnly)
        let other = try svc.create(name: "  ")
        #expect(other.name == "Untitled Project")
        try svc.rename(other, to: "Beta")
        #expect(svc.list().map(\.name) == ["Beta", "Collab"])

        // Local raw records linked by transcript ID go with the project.
        let tid = try #require(w.project.transcripts.first?.id)
        let raw = w.controller.insertLocal(RawTranscript.self, in: w.ctx)
        raw.transcriptID = tid
        let entry = w.controller.insertLocal(PlaceholderEntry.self, in: w.ctx)
        entry.transcriptID = tid
        let unrelated = w.controller.insertLocal(PlaceholderEntry.self, in: w.ctx)
        unrelated.transcriptID = UUID()
        try w.ctx.save()
        try svc.delete(w.project)
        #expect(svc.list().map(\.name) == ["Beta"])
        #expect(w.ctx.fetchAll(RawTranscript.self).isEmpty)
        #expect(w.ctx.fetchAll(PlaceholderEntry.self) == [unrelated])
        #expect(w.ctx.fetchAll(SpeakerTurn.self).isEmpty)
    }

    @Test func deletingATranscriptRemovesItsRawRecordsAndAudio() throws {
        let w = try CollabWorld()
        let transcript = try #require(w.project.transcripts.first)
        let tid = try #require(transcript.id)
        let dir = w.controller.rawMediaDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).wav"
        let file = dir.appending(path: name)
        try Data([0]).write(to: file)
        let media = w.controller.insertLocal(RawMedia.self, in: w.ctx)
        media.transcriptID = tid
        media.relativePath = name
        let raw = w.controller.insertLocal(RawTranscript.self, in: w.ctx)
        raw.transcriptID = tid
        try w.ctx.save()

        try ProjectService(w.edit("coder-a")).delete(transcript)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(w.ctx.fetchAll(RawMedia.self).isEmpty)
        #expect(w.ctx.fetchAll(RawTranscript.self).isEmpty)
    }

    @Test func sharingIsUnavailableWithoutCloudKit() throws {
        let w = try CollabWorld()
        let sharing = ProjectSharing(controller: w.controller)
        #expect(!sharing.isAvailable)
        #expect(sharing.cloudKitContainer == nil)
        #expect(sharing.existingShare(for: w.project) == nil)
        #expect(sharing.participants(of: w.project).isEmpty)
        #expect(sharing.participantNames().isEmpty)
    }

    @Test func onlyTheOwnerCanDeleteAProject() throws {
        let w = try CollabWorld()
        let service = ProjectService(w.edit("coder-a"))
        let shared = Project(context: w.ctx)
        shared.id = UUID()
        shared.name = "Shared with me"
        w.ctx.assign(shared, to: w.controller.sharedStore)
        try w.ctx.save()

        #expect(service.canDelete(w.project))
        #expect(!service.canDelete(shared))
        #expect(throws: SharingError.notOwner) { try service.delete(shared) }
        #expect(!shared.isDeleted && shared.managedObjectContext != nil)
        try service.delete(w.project)
        #expect(w.project.managedObjectContext == nil || w.project.isDeleted)
    }
}
