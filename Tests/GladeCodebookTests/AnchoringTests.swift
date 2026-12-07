import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport
import Testing

func R(_ a: Int, _ b: Int) -> NSRange { NSRange(location: a, length: b - a) }

/// Excerpt [10, 20) in every case.
@Suite("TextChange anchoring rules")
struct TextChangeTests {
    let excerpt = R(10, 20)

    func map(_ loc: Int, old: Int, new: Int) -> NSRange {
        TextChange(location: loc, oldLength: old, newLength: new).map(excerpt)
    }

    @Test func editEntirelyBeforeShiftsBothOffsets() {
        #expect(map(5, old: 0, new: 3) == R(13, 23))  // insertion
        #expect(map(2, old: 3, new: 0) == R(7, 17))  // deletion
        #expect(map(7, old: 3, new: 5) == R(12, 22))  // replacement ending exactly at the start
    }

    @Test func editEntirelyInsideMovesTheEnd() {
        #expect(map(15, old: 0, new: 3) == R(10, 23))
        #expect(map(12, old: 4, new: 1) == R(10, 17))
        #expect(map(10, old: 2, new: 5) == R(10, 23))  // replacement starting at the start, inside
        #expect(map(17, old: 3, new: 0) == R(10, 17))  // deletion ending at the end, inside
    }

    @Test func editEntirelyAfterChangesNothing() {
        #expect(map(25, old: 0, new: 4) == excerpt)
        #expect(map(20, old: 3, new: 0) == excerpt)  // starts exactly at the end
        #expect(map(22, old: 2, new: 9) == excerpt)
    }

    @Test func insertionExactlyAtStartGoesBefore() {
        #expect(map(10, old: 0, new: 4) == R(14, 24))
    }

    @Test func insertionExactlyAtEndGoesAfter() {
        #expect(map(20, old: 0, new: 4) == excerpt)
    }

    @Test func editCrossingTheStartGrowsToIncludeIt() {
        // Replace [8, 12) with 6 units: the excerpt starts at the edit and keeps its end text.
        #expect(map(8, old: 4, new: 6) == R(8, 22))
        // Delete [8, 12): starts where the deletion was.
        #expect(map(8, old: 4, new: 0) == R(8, 16))
    }

    @Test func editCrossingTheEndGrowsToIncludeIt() {
        // Replace [18, 22) with 1 unit: ends after the new text.
        #expect(map(18, old: 4, new: 1) == R(10, 19))
        #expect(map(18, old: 4, new: 7) == R(10, 25))
    }

    @Test func editCoveringTheWholeExcerptBecomesTheNewText() {
        #expect(map(5, old: 20, new: 3) == R(5, 8))
        #expect(map(5, old: 20, new: 0).length == 0)
    }

    @Test func changeFoundByCommonPrefixAndSuffix() {
        #expect(TextChange.between("abc", "abc") == nil)
        #expect(TextChange.between("hello world", "hello brave world") == TextChange(location: 6, oldLength: 0, newLength: 6))
        #expect(TextChange.between("the cat sat", "the dog sat") == TextChange(location: 4, oldLength: 3, newLength: 3))
        #expect(TextChange.between("abcdef", "abef") == TextChange(location: 2, oldLength: 2, newLength: 0))
        // UTF-16 units: an emoji is two units.
        #expect(TextChange.between("a b", "a 😀 b") == TextChange(location: 2, oldLength: 0, newLength: 3))
    }
}

@MainActor
@Suite("TurnEditService")
struct TurnEditServiceTests {
    @Test func editBeforeShiftsCodingsAndNotesAndKeepsQuotedText() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let coding = try w.coding(code, by: "coder-a", w.range("brown fox").location, 9)
        let note = try NoteService(w.edit("coder-b")).create(on: w.turns[0], range: w.range("lazy dog"), body: "n")
        try TurnEditService(w.edit("coder-b")).edit(w.turns[0], newText: "The very quick brown fox jumps over the lazy dog.")
        #expect(w.text(coding) == "brown fox")
        #expect(coding.quotedText == "brown fox")
        #expect(note.quotedText == "lazy dog")
        #expect((w.turns[0].text as NSString).substring(with: note.range) == "lazy dog")
        #expect(w.turns[0].textRevision == 1)
        #expect(!w.ctx.hasChanges)  // saved in the same save
    }

    @Test func editInsideStaysPartOfTheExcerpt() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let coding = try w.coding(code, by: "coder-a", w.range("brown fox").location, 9)
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quick brown red fox jumps over the lazy dog.")
        #expect(w.text(coding) == "brown red fox")
        #expect(coding.quotedText == "brown red fox")
        #expect(!coding.needsReanchor)
    }

    @Test func editOutsideDoesNotChangeCoveredWords() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let coding = try w.coding(code, by: "coder-a", w.range("quick").location, 5)
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quick brown fox leaps over the lazy cat.")
        #expect(w.text(coding) == "quick")
        #expect(coding.range == R(4, 9))
    }

    @Test func insertionsAtExcerptEdges() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        // "brown" is [10, 15).
        let coding = try w.coding(code, by: "coder-a", 10, 5)
        #expect(w.text(coding) == "brown")
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quick XYbrown fox jumps over the lazy dog.")
        #expect(w.text(coding) == "brown")  // insertion at the start goes before
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quick XYbrownZ fox jumps over the lazy dog.")
        #expect(w.text(coding) == "brown")  // insertion at the end goes after
    }

    @Test func editCrossingABoundaryGrowsTheExcerpt() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let coding = try w.coding(code, by: "coder-a", w.range("brown fox").location, 9)
        // "ick b" [6, 11) becomes "ack-": the edit crosses the excerpt's start.
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quack-rown fox jumps over the lazy dog.")
        #expect(w.text(coding) == "ack-rown fox")
        #expect(coding.quotedText == "ack-rown fox")
        // "fox jumps" crosses the end: "fox j" [15, 20) becomes "cat l".
        let c2 = try w.coding(code, by: "coder-b", w.range("rown fox").location, 8)
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quack-rown cat lumps over the lazy dog.")
        #expect(w.text(c2) == "rown cat l")
    }

    @Test func deletingTheWholeExcerptNeedsReanchor() throws {
        let w = try TestWorld()
        let code = try w.code("Animals")
        let coding = try w.coding(code, by: "coder-a", w.range("brown fox ").location, 10)
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: "The quick jumps over the lazy dog.")
        #expect(coding.range.length == 0)
        #expect(coding.needsReanchor)
    }

    @Test func noChangeIsANoOp() throws {
        let w = try TestWorld()
        try TurnEditService(w.edit("coder-a")).edit(w.turns[0], newText: w.turns[0].text)
        #expect(w.turns[0].textRevision == 0)
    }
}

@MainActor
@Suite("Reanchorer")
struct ReanchorerTests {
    @Test func staticRules() {
        let text = "one two three two"
        #expect(Reanchorer.reanchor(turnText: text, range: R(4, 7), quoted: "two") == (.unchanged, R(4, 7)))
        #expect(Reanchorer.reanchor(turnText: text, range: R(0, 3), quoted: "three") == (.moved, R(8, 13)))
        #expect(Reanchorer.reanchor(turnText: text, range: R(0, 3), quoted: "four").0 == .needsAttention)
        #expect(Reanchorer.reanchor(turnText: text, range: R(0, 3), quoted: "two").0 == .needsAttention)
        // Overlapping occurrences count as several matches.
        #expect(Reanchorer.reanchor(turnText: "aaa", range: R(0, 1), quoted: "aa").0 == .needsAttention)
        // Out-of-range offsets are searched for.
        #expect(Reanchorer.reanchor(turnText: text, range: R(40, 45), quoted: "three") == (.moved, R(8, 13)))
    }

    /// Simulates a coding made on old text arriving after an edit: offsets no longer match.
    func stale(_ w: TestWorld, quoted: String, at r: NSRange) throws -> Coding {
        let code = try w.code("C\(UUID().uuidString.prefix(4))")
        let c = try w.coding(code, by: "coder-b", r.location, r.length)
        c.quotedText = quoted
        try w.ctx.save()
        return c
    }

    @Test func oneMatchMovesTheOffsets() throws {
        let w = try TestWorld()
        let c = try stale(w, quoted: "lazy dog", at: R(0, 3))
        #expect(Reanchorer(w.edit("coder-a")).check(c) == .moved)
        #expect(w.text(c) == "lazy dog")
        #expect(!c.needsReanchor)
    }

    @Test func zeroMatchesNeedAttention() throws {
        let w = try TestWorld()
        let c = try stale(w, quoted: "sleepy cat", at: R(0, 3))
        #expect(Reanchorer(w.edit("coder-a")).check(c) == .needsAttention)
        #expect(c.needsReanchor)
        #expect(c.range == R(0, 3))
    }

    @Test func severalMatchesNeedAttention() throws {
        let w = try TestWorld()
        // "o" occurs in "brown", "fox", "over", and "dog".
        let c = try stale(w, quoted: "o", at: R(0, 3))
        #expect(Reanchorer(w.edit("coder-a")).check(c) == .needsAttention)
        #expect(c.needsReanchor)
        #expect(c.range == R(0, 3))
    }

    @Test func notesFollowTheSameRulesAndPlaceAgainClearsTheFlag() throws {
        let w = try TestWorld()
        let note = try NoteService(w.edit("coder-a")).create(on: w.turns[0], range: R(0, 3), body: "b")
        note.quotedText = "jumps"
        #expect(Reanchorer(w.edit("coder-a")).check(note) == .moved)
        #expect(note.range == w.range("jumps"))
        note.quotedText = "nowhere"
        #expect(Reanchorer(w.edit("coder-a")).check(note) == .needsAttention)
        try Reanchorer(w.edit("coder-a")).placeAgain(note, range: w.range("lazy"))
        #expect(!note.needsReanchor)
        #expect(note.quotedText == "lazy")
    }

    @Test func placeAgainRefusesARangeOutsideTheTurnOrFromAnotherTurn() throws {
        let w = try TestWorld()
        let r = Reanchorer(w.edit("coder-a"))
        let note = try NoteService(w.edit("coder-a")).create(on: w.turns[0], range: R(0, 3), body: "b")
        let c = try w.coding(try w.code("A"), by: "coder-a", 4, 5)
        // Fits inside turn 1 but runs past the end of turn 0.
        let past = R(40, 60)
        #expect(throws: CodingError.outOfBounds) { try r.placeAgain(note, range: past) }
        #expect(throws: CodingError.outOfBounds) { try r.placeAgain(c, range: past) }
        // A selection made in another turn is refused even when its offsets fit.
        #expect(throws: CodingError.differentTurn) { try r.placeAgain(note, range: R(4, 9), in: w.turns[1]) }
        #expect(throws: CodingError.differentTurn) { try r.placeAgain(c, range: R(10, 15), in: w.turns[1]) }
        #expect(note.range == R(0, 3))
        #expect(c.range == R(4, 9))
        try r.placeAgain(note, range: R(4, 9), in: w.turns[0])
        #expect(note.quotedText == "quick")
    }

    @Test func checkAllSavesAndPlaceAgainForCodings() throws {
        let w = try TestWorld()
        let c = try stale(w, quoted: "nowhere", at: R(0, 3))
        try Reanchorer(w.edit("coder-a")).checkAll(turns: [w.turns[0]], codings: [], notes: [])
        #expect(c.needsReanchor)
        #expect(!w.ctx.hasChanges)
        try Reanchorer(w.edit("coder-b")).placeAgain(c, range: w.range("fox"))
        #expect(!c.needsReanchor)
        #expect(c.quotedText == "fox")
    }
}
