import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport
import Testing

@MainActor
@Suite("CodingEditor.restore")
struct CodingRestoreTests {
    @Test func restoreOwnCodingRecreatesItWithSameID() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        #expect(w.allCodings.isEmpty)

        let restored = try CodingEditor(w.edit("coder-a")).restore(snap)
        #expect(w.allCodings.count == 1)
        #expect(restored.id == snap.id)
        #expect(restored.coderID == "coder-a")
        #expect(restored.code == a)
        #expect(w.text(restored) == "quick")
    }

    @Test func restoreOthersCodingDeletesTheRemovalNotice() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-b")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        #expect(w.ctx.fetchAll(CodingRemoval.self).count == 1)

        let restored = try CodingEditor(w.edit("coder-a")).restore(snap)
        #expect(w.ctx.fetchAll(CodingRemoval.self).isEmpty)
        #expect(restored.coderID == "coder-b")
        #expect(restored.lastEditedByCoderID == "coder-a")
    }

    @Test func restoreFailsWhenTurnTextChanged() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        w.turns[0].text = "The slow brown fox jumps over the lazy dog."
        try w.ctx.save()

        #expect(throws: CodingError.textChanged) { try CodingEditor(w.edit("coder-a")).restore(snap) }
        #expect(w.allCodings.isEmpty)
    }

    @Test func restoreFailsWhenTurnDeleted() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        w.ctx.delete(w.turns[0])
        try w.ctx.save()

        #expect(throws: CodingError.missingTurn) { try CodingEditor(w.edit("coder-a")).restore(snap) }
        #expect(w.allCodings.isEmpty)
    }

    @Test func restoreIsRejectedWhenCodingExists() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))

        #expect(throws: CodingError.alreadyPresent) { try CodingEditor(w.edit("coder-a")).restore(snap) }
        #expect(w.allCodings.count == 1)
    }

    @Test func restoreRejectsAnEquivalentCodingMadeSince() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        // Re-applied in another window (a different undo stack): a new id.
        try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))

        #expect(throws: CodingError.alreadyPresent) { try CodingEditor(w.edit("coder-a")).restore(snap) }
        #expect(w.allCodings.count == 1)
    }

    @Test func restoreRefusedWhenCodeWasMerged() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)
        _ = try MergeService(w.edit("coder-a")).merge([a], into: b)

        #expect(throws: CodingError.codeMerged) { try CodingEditor(w.edit("coder-a")).restore(snap) }
        #expect(w.allCodings.isEmpty)
    }

    @Test func restoreUsesCurrentTurnTextNotSnapshot() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let c = try CodingEditor(w.edit("coder-a")).create(code: a, turn: w.turns[0], range: w.range("quick"))
        let snap = try #require(CodingSnapshot(c))
        try CodingEditor(w.edit("coder-a")).remove(c)

        let restored = try CodingEditor(w.edit("coder-a")).restore(snap)
        let live = (w.turns[0].text as NSString).substring(with: restored.range)
        #expect(restored.quotedText == live)
    }
}
