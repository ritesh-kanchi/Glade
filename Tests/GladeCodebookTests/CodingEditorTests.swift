import CoreData
import Foundation
@testable import GladeCodebook
import GladeStore
import GladeTestSupport
import Testing

@MainActor
@Suite("CodingEditor.changeCode")
struct ChangeCodeTests {
    @Test func changingToACodeTheCoderAlreadyHasOnTheExcerptLeavesItOnce() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        let onA = try w.coding(a, by: "coder-a", 4, 5)
        let onB = try w.coding(b, by: "coder-a", 4, 5)
        try CodingEditor(w.edit("coder-a")).changeCode(onA, to: b)
        #expect(w.allCodings == [onB])
    }

    @Test func anotherCodersCodingOnTheSameTextIsNotADuplicate() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        let mine = try w.coding(a, by: "coder-a", 4, 5)
        try w.coding(b, by: "coder-b", 4, 5)
        try CodingEditor(w.edit("coder-a")).changeCode(mine, to: b)
        #expect(w.allCodings.count == 2)
        #expect(w.allCodings.allSatisfy { $0.code == b })
    }

    @Test func applyingSuggestionsInABatchDoesNotDuplicateEither() throws {
        let w = try TestWorld()
        let a = try w.code("A")
        let b = try w.code("B")
        let first = try w.coding(a, by: "coder-a", 4, 5)
        let onB = try w.coding(b, by: "coder-a", 4, 5)
        let queue = ReviewQueue(w.edit("coder-a"))
        try queue.decide(first, .change(to: b), save: false)
        try w.ctx.save()
        #expect(w.allCodings == [onB])
    }
}
