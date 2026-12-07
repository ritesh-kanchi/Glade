import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport
import Testing

@MainActor
@Suite("Merge, undo, and remapping")
struct MergeTests {
    struct Setup {
        let w: TestWorld
        let a: Code, b: Code, target: Code
        let aDup: Coding  // coder-a, A on [0,5): duplicate of coder-a's target coding
        let aOther: Coding  // coder-b, A on [0,5)
        let bCoding: Coding  // coder-a, B on [6,10)
        let targetCoding: Coding  // coder-a, Target on [0,5)
    }

    func setup() throws -> Setup {
        let w = try TestWorld()
        let a = try w.code("A", revision: 2)
        let b = try w.code("B")
        let target = try w.code("Target", revision: 1)
        let aDup = try w.coding(a, by: "coder-a", 0, 5)
        let aOther = try w.coding(a, by: "coder-b", 0, 5)
        let bCoding = try w.coding(b, by: "coder-a", 6, 4)
        let targetCoding = try w.coding(target, by: "coder-a", 0, 5)
        aOther.seenRevision = 1  // queued under A before the merge
        try w.ctx.save()
        return Setup(w: w, a: a, b: b, target: target, aDup: aDup, aOther: aOther, bCoding: bCoding,
            targetCoding: targetCoding)
    }

    @Test func mergeRelabelsAndRemovesDuplicatesInOneSave() throws {
        let s = try setup()
        let aDupID = try #require(s.aDup.id)
        let change = try MergeService(s.w.edit("coder-c")).merge([s.a, s.b], into: s.target)
        #expect(!s.w.ctx.hasChanges)

        #expect(s.w.ctx.fetchByID(Coding.self, aDupID) == nil)  // duplicate deleted
        #expect(s.aOther.code == s.target)
        #expect(s.bCoding.code == s.target)
        #expect(s.aOther.seenRevision == s.target.definitionRevision)
        #expect(s.aOther.lastEditedByCoderID == "coder-c")
        #expect(s.target.codings.count == 3)
        #expect(s.a.codings.isEmpty && s.b.codings.isEmpty)
        #expect(s.a.mergedIntoCodeID == s.target.id)
        #expect(s.b.mergedIntoCodeID == s.target.id)
        #expect(s.target.mergedIntoCodeID == nil)

        #expect(change.kind == .merge)
        #expect(change.codeID == s.target.id)
        #expect(change.authorCoderID == "coder-c")
        let payload = try JSONDecoder().decode(MergeUndoPayload.self, from: try #require(change.undoPayload))
        #expect(Set(payload.relabeled.map(\.codingID)) == Set([s.aOther.id!, s.bCoding.id!]))
        #expect(payload.relabeled.first { $0.codingID == s.aOther.id }?.fromCodeID == s.a.id)
        #expect(payload.deleted.count == 1)
        let d = try #require(payload.deleted.first)
        #expect(d.codingID == aDupID)
        #expect(d.codeID == s.a.id && d.coderID == "coder-a" && d.turnID == s.w.turns[0].id)
        #expect(d.startOffset == 0 && d.endOffset == 5 && d.quotedText == "The q")
        // The stored JSON has the keys the design names.
        let json = try #require(try JSONSerialization.jsonObject(with: change.undoPayload!) as? [String: Any])
        #expect(json["relabeled"] != nil && json["deleted"] != nil)
    }

    @Test func coderWithSeveralMergedCodesOnOneRangeEndsUpWithTheTargetOnce() throws {
        let w = try TestWorld()
        let a = try w.code("A"), b = try w.code("B"), t = try w.code("T")
        try w.coding(a, by: "coder-a", 4, 5)
        try w.coding(b, by: "coder-a", 4, 5)
        try w.coding(b, by: "coder-b", 4, 5)
        try MergeService(w.edit("coder-a")).merge([a, b], into: t)
        let onRange = t.codings.filter { $0.range == R(4, 9) }
        #expect(onRange.filter { $0.coderID == "coder-a" }.count == 1)
        #expect(onRange.filter { $0.coderID == "coder-b" }.count == 1)
        #expect(w.allCodings.count == 2)
    }

    @Test func undoRestoresEverythingAsAtMergeTime() throws {
        let s = try setup()
        let aDupID = try #require(s.aDup.id)
        let change = try MergeService(s.w.edit("coder-c")).merge([s.a, s.b], into: s.target)
        try MergeService(s.w.edit("coder-c")).undo(change)

        let restored = try #require(s.w.ctx.fetchByID(Coding.self, aDupID))
        #expect(restored.code == s.a)
        #expect(restored.coderID == "coder-a")
        #expect(restored.range == R(0, 5))
        #expect(restored.quotedText == "The q")
        #expect(restored.turn == s.w.turns[0])
        #expect(s.aOther.code == s.a)
        #expect(s.aOther.seenRevision == 1)  // back in A's queue as before
        #expect(s.bCoding.code == s.b)
        #expect(s.targetCoding.code == s.target)
        #expect(s.a.mergedIntoCodeID == nil && s.b.mergedIntoCodeID == nil)
        #expect(change.undone)
        #expect(s.w.allCodings.count == 4)
        #expect(throws: MergeError.alreadyUndone) { try MergeService(s.w.edit("coder-c")).undo(change) }
    }

    @Test func undoRefusedAfterARelabeledCodingIsEdited() async throws {
        let s = try setup()
        let change = try MergeService(s.w.edit("coder-c")).merge([s.a, s.b], into: s.target)
        // MergeService detects edits by `lastEditedAt` with a 10 ms tolerance.
        try await Task.sleep(for: .milliseconds(50))
        try CodingEditor(s.w.edit("coder-b")).changeRange(s.aOther, to: R(0, 3))
        #expect(throws: MergeError.self) { try MergeService(s.w.edit("coder-c")).undo(change) }
        // Nothing changed.
        #expect(s.a.mergedIntoCodeID == s.target.id)
        #expect(s.bCoding.code == s.target)
        #expect(!change.undone)
        #expect(s.w.allCodings.count == 3)
    }

    @Test func undoRefusedAfterARelabeledCodingIsRecoded() throws {
        let s = try setup()
        let other = try s.w.code("Other")
        let change = try MergeService(s.w.edit("coder-c")).merge([s.a, s.b], into: s.target)
        try CodingEditor(s.w.edit("coder-a")).changeCode(s.bCoding, to: other)
        #expect(throws: MergeError.self) { try MergeService(s.w.edit("coder-c")).undo(change) }
    }

    @Test func undoRefusedAfterARelabeledCodingIsRemoved() throws {
        let s = try setup()
        let change = try MergeService(s.w.edit("coder-c")).merge([s.a, s.b], into: s.target)
        try CodingEditor(s.w.edit("coder-a")).remove(s.bCoding)
        #expect(throws: MergeError.self) { try MergeService(s.w.edit("coder-c")).undo(change) }
        #expect(s.a.mergedIntoCodeID == s.target.id)
    }

    @Test func undoRefusedAfterADeletedCodingsTurnIsEdited() throws {
        // The deleted duplicate is on turn 1; relabeled codings are on turn 0.
        let w = try TestWorld()
        let a = try w.code("A"), t = try w.code("T")
        try w.coding(a, by: "coder-a", turn: 1, 3, 6)
        try w.coding(t, by: "coder-a", turn: 1, 3, 6)
        let relabeled = try w.coding(a, by: "coder-b", turn: 0, 0, 3)
        let change = try MergeService(w.edit("coder-a")).merge([a], into: t)
        try TurnEditService(w.edit("coder-b")).edit(w.turns[1], newText: w.turns[1].text + " Always.")
        #expect(throws: MergeError.self) { try MergeService(w.edit("coder-a")).undo(change) }
        #expect(relabeled.code == t)
        #expect(a.mergedIntoCodeID == t.id)
    }

    @Test func cycleRefusal() throws {
        let w = try TestWorld()
        let a = try w.code("A"), b = try w.code("B"), c = try w.code("C"), d = try w.code("D")
        #expect(throws: MergeError.targetIsSource) { try MergeService(w.edit("x")).merge([a, b], into: a) }
        try MergeService(w.edit("x")).merge([a], into: b)
        // Target A was merged into the source B.
        #expect(throws: MergeError.cycle) { try MergeService(w.edit("x")).merge([b], into: a) }
        try MergeService(w.edit("x")).merge([b], into: c)
        // Target A reaches source C through a chain (A → B → C).
        #expect(throws: MergeError.cycle) { try MergeService(w.edit("x")).merge([c, d], into: a) }
        #expect(c.mergedIntoCodeID == nil && d.mergedIntoCodeID == nil)
    }

    @Test func chainEndFollowsAtMost50Links() throws {
        let w = try TestWorld()
        var codes: [Code] = []
        for i in 0..<60 { codes.append(try w.code("K\(i)")) }
        for i in 0..<59 { codes[i].mergedIntoCodeID = codes[i + 1].id }
        #expect(MergeService.chainEnd(of: codes[55], in: w.project) == codes[59])
        #expect(MergeService.chainEnd(of: codes[0], in: w.project) == codes[50])
        // A cycle in synced data does not loop forever.
        codes[59].mergedIntoCodeID = codes[58].id
        _ = MergeService.chainEnd(of: codes[58], in: w.project)
    }

    @Test func lateCodingIsRemappedThroughTheChain() throws {
        let w = try TestWorld()
        let a = try w.code("A"), b = try w.code("B"), c = try w.code("C", revision: 3)
        try MergeService(w.edit("x")).merge([a], into: b)
        try MergeService(w.edit("x")).merge([b], into: c)
        // A coding made offline on A arrives after both merges.
        let late = w.controller.insertCloud(Coding.self, project: w.project, in: w.ctx)
        late.turn = w.turns[0]
        late.code = a
        late.coderID = "coder-offline"
        late.startOffset = 4
        late.endOffset = 9
        try w.ctx.save()
        let n = try MergedCodeRemapper(w.edit("coder-a")).remap([late])
        #expect(n == 1)
        #expect(late.code == c)
        #expect(late.seenRevision == 3)
    }

    @Test func remapRemovesTheResultingDuplicateKeepingTheLowestID() throws {
        let w = try TestWorld()
        let a = try w.code("A"), t = try w.code("T")
        try MergeService(w.edit("x")).merge([a], into: t)
        let existing = try w.coding(t, by: "coder-b", 4, 5)
        let late = w.controller.insertCloud(Coding.self, project: w.project, in: w.ctx)
        late.turn = w.turns[0]
        late.code = a
        late.coderID = "coder-b"
        late.startOffset = 4
        late.endOffset = 9
        try w.ctx.save()
        let keep = min(existing.id!.uuidString, late.id!.uuidString)
        try MergedCodeRemapper(w.edit("coder-a")).remapAll(in: w.project)
        let remaining = w.allCodings
        #expect(remaining.count == 1)
        #expect(remaining.first?.id?.uuidString == keep)
        #expect(remaining.first?.code == t)
    }

    @Test func twoStoresApplyingTheSameRemapEndInTheSameStateWithoutNewRecords() throws {
        func run() throws -> (codings: Set<UUID>, removals: Int, changes: Int, proposals: Int) {
            let controller = TestStores.make()
            let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
            let ctx = controller.viewContext
            let source = try #require(project.codes.first { $0.name == "AI trust" })
            let target = try #require(project.codes.first { $0.name == "Trust in AI" })
            // The merge itself arrives from iCloud: mark it as merged as the sync would.
            source.mergedIntoCodeID = target.id
            try ctx.save()
            let changesBefore = ctx.fetchAll(CodebookChange.self).count
            try MergedCodeRemapper(EditContext(controller: controller, context: ctx, coderID: "local"))
                .remapAll(in: project)
            #expect(source.codings.isEmpty)
            return (
                Set(ctx.fetchAll(Coding.self).compactMap(\.id)), ctx.fetchAll(CodingRemoval.self).count,
                ctx.fetchAll(CodebookChange.self).count - changesBefore, ctx.fetchAll(Proposal.self).count
            )
        }
        let one = try run()
        let two = try run()
        #expect(one.codings == two.codings)
        #expect(one.removals == 0 && two.removals == 0)
        #expect(one.changes == 0 && two.changes == 0)
        #expect(one.proposals == 0 && two.proposals == 0)
    }

    @Test func fixtureMergeLeavesNoDuplicateExcerpts() throws {
        let controller = TestStores.make()
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        let ctx = EditContext(controller: controller, context: controller.viewContext, coderID: "coder-a")
        let a = try #require(project.codes.first { $0.name == "AI trust" })
        let t = try #require(project.codes.first { $0.name == "Trust in AI" })
        let total = a.codings.count + t.codings.count
        try MergeService(ctx).merge([a], into: t)
        let keys = t.codings.map { MergeService.key($0) }
        #expect(Set(keys).count == keys.count)
        #expect(t.codings.count <= total)
        #expect(a.codings.isEmpty)
        #expect(!project.activeCodes.contains(a))
    }
}
