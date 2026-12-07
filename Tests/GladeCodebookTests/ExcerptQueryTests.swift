import Foundation
import GladeStore
import GladeTestSupport
import Testing

@testable import GladeCodebook

@MainActor
@Suite struct ExcerptQueryTests {
    @Test func anyMatchGroupsCodingsByRangeAndHonorsCoderAndVisibility() throws {
        let w = try TestWorld()
        let tools = try w.code("Tools")
        let policy = try w.code("Policy")
        let other = try w.code("Other")
        let r = w.range("we email files to ourselves", turn: 2)
        try w.coding(policy, by: "coder-a", turn: 2, r.location, r.length)
        try w.coding(tools, by: "coder-b", turn: 2, r.location, r.length)
        try w.coding(tools, by: "coder-a", turn: 1, 0, 10)
        try w.coding(other, by: "coder-a", turn: 0, 0, 5)

        let any = ExcerptQuery(codes: [tools, policy]).run(in: w.project)
        #expect(any.count == 2)
        let shared = try #require(any.first { $0.range == r })
        #expect(Set(shared.codes.map(\.name)) == ["Tools", "Policy"])
        #expect(shared.coderIDs == ["coder-a", "coder-b"])
        #expect(shared.text == "we email files to ourselves")

        let mine = ExcerptQuery(codes: [tools, policy], coders: ["coder-a"]).run(in: w.project)
        #expect(mine.count == 2)
        #expect(mine.allSatisfy { $0.coderIDs == ["coder-a"] })

        let visible = ExcerptQuery(codes: [tools]).run(in: w.project) { $0.coderID == "coder-b" }
        #expect(visible.count == 1)
        #expect(ExcerptQuery(codes: []).run(in: w.project).isEmpty)
    }

    @Test func allMatchFindsTextCarryingEverySelectedCode() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        let c = try w.code("C")
        // Turn 1: A on "export the data", B on "the data to a spreadsheet" → overlap "the data".
        let ra = w.range("export the data", turn: 1)
        let rb = w.range("the data to a spreadsheet", turn: 1)
        try w.coding(a, by: "coder-a", turn: 1, ra.location, ra.length)
        try w.coding(b, by: "coder-b", turn: 1, rb.location, rb.length)
        // Turn 2: only A.
        try w.coding(a, by: "coder-a", turn: 2, 0, 10)

        let both = ExcerptQuery(codes: [a, b], match: .all).run(in: w.project)
        #expect(both.count == 1)
        #expect(both[0].text == "the data")
        #expect(Set(both[0].codes.map(\.name)) == ["A", "B"])

        // A code that is never applied with the others yields nothing.
        #expect(ExcerptQuery(codes: [a, b, c], match: .all).run(in: w.project).isEmpty)
        // Non-overlapping codes in the same turn do not match.
        let rc = w.range("large files", turn: 1)
        try w.coding(c, by: "coder-a", turn: 1, rc.location, rc.length)
        #expect(ExcerptQuery(codes: [a, c], match: .all).run(in: w.project).isEmpty)
    }

    @Test func overlapBreakdownCountsEachStretchUnderItsExactCodeSet() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        // Turn 1: A on "export the data", B on "the data to a spreadsheet".
        // Stretches: "export " (A), "the data" (A + B), " to a spreadsheet" (B).
        let ra = w.range("export the data", turn: 1)
        let rb = w.range("the data to a spreadsheet", turn: 1)
        try w.coding(a, by: "coder-a", turn: 1, ra.location, ra.length)
        try w.coding(b, by: "coder-b", turn: 1, rb.location, rb.length)
        // Turn 2: only A.
        try w.coding(a, by: "coder-a", turn: 2, 0, 10)

        let combos = ExcerptQuery(codes: [a, b]).overlapBreakdown(in: w.project)
        let byLabel = Dictionary(uniqueKeysWithValues: combos.map { ($0.label, $0) })
        #expect(byLabel["A"]?.count == 2)
        #expect(byLabel["A + B"]?.count == 1)
        #expect(byLabel["B"]?.count == 1)
        #expect(byLabel["A + B"]?.regions.first?.text == "the data")
        #expect(combos.first?.label == "A")
        // Visibility filters codings before splitting.
        let onlyA = ExcerptQuery(codes: [a, b]).overlapBreakdown(in: w.project) { $0.coderID == "coder-a" }
        #expect(onlyA.map(\.label) == ["A"])
        #expect(onlyA.first?.count == 2)
        #expect(ExcerptQuery(codes: []).overlapBreakdown(in: w.project).isEmpty)
    }

    @Test func transcriptFilterAndFixtureProject() throws {
        let c = TestStores.make()
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: c)
        let workarounds = try #require(project.activeCodes.first { $0.name == "Workarounds" })
        let all = ExcerptQuery(codes: [workarounds]).run(in: project)
        #expect(all.count >= 8)
        let first = try #require(project.orderedTranscripts.first)
        let one = ExcerptQuery(codes: [workarounds], transcripts: [first]).run(in: project)
        #expect(one.allSatisfy { $0.transcript == first })
        #expect(one.count < all.count)
    }
}
