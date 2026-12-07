import CoreData
import Foundation
@testable import GladeEmbeddings
import GladeStore
import GladeTestSupport
import NaturalLanguage
import Testing

extension Tag {
    @Tag static var onDevice: Self
}

@Suite("Vector math")
struct VectorMathTests {
    @Test func cosine() {
        #expect(VectorMath.cosine([1, 0], [1, 0]) == 1)
        #expect(VectorMath.cosine([1, 0], [0, 1]) == 0)
        #expect(abs(VectorMath.cosine([1, 0], [-1, 0]) + 1) < 1e-6)
        #expect(abs(VectorMath.cosine([1, 1], [2, 2]) - 1) < 1e-6)
        #expect(abs(VectorMath.cosine([3, 4], [4, 3]) - 0.96) < 1e-6)
        // Degenerate inputs give 0, not NaN.
        #expect(VectorMath.cosine([0, 0], [1, 0]) == 0)
        #expect(VectorMath.cosine([1], [1, 0]) == 0)
        #expect(VectorMath.cosine([], []) == 0)
    }

    @Test func mean() {
        #expect(VectorMath.mean([]) == nil)
        #expect(VectorMath.mean([[1, 2]]) == [1, 2])
        #expect(VectorMath.mean([[1, 2], [3, 6]]) == [2, 4])
        #expect(VectorMath.mean([[0, 0, 3], [0, 3, 0], [3, 0, 0]]) == [1, 1, 1])
    }

    @Test func hashingProviderIsDeterministicAndIgnoresStopwords() throws {
        let p = HashingEmbeddingProvider(dimension: 64)
        #expect(try p.embed("spreadsheet timeout") == p.embed("Spreadsheet, TIMEOUT!"))
        #expect(try p.embed("the and of").allSatisfy { $0 == 0 })
        #expect(try p.embed("x").count == 64)
        #expect(p.modelID == "hashing-64")
    }
}

@MainActor
@Suite("Code vectors")
struct CodeVectorTests {
    let controller = TestStores.make()
    var ctx: NSManagedObjectContext { controller.viewContext }

    func makeProject() throws -> (Project, SpeakerTurn) {
        let p = controller.insertCloud(Project.self, project: nil, in: ctx)
        let t = controller.insertCloud(GladeStore.Transcript.self, project: p, in: ctx)
        t.project = p
        let turn = controller.insertCloud(SpeakerTurn.self, project: p, in: ctx)
        turn.transcript = t
        turn.text = "placeholder"
        return (p, turn)
    }

    func code(_ p: Project, _ name: String, _ def: String) -> Code {
        let c = controller.insertCloud(Code.self, project: p, in: ctx)
        c.project = p
        c.name = name
        c.definition = def
        return c
    }

    @Test func snapshotUsesDefinitionAndTenMostRecentCodings() throws {
        let (p, turn) = try makeProject()
        let c = code(p, "Workarounds", "Ways around tool limits.")
        let base = Date(timeIntervalSince1970: 1_000_000)
        for i in 0..<14 {
            let coding = controller.insertCloud(Coding.self, project: p, in: ctx)
            coding.code = c
            coding.turn = turn
            coding.quotedText = "excerpt \(i)"
            coding.createdAt = base.addingTimeInterval(Double(i))
        }
        try ctx.save()
        let s = try #require(CodeSnapshot.make(c))
        #expect(s.id == c.id)
        #expect(s.definition.contains("Ways around tool limits."))
        #expect(s.recentCodingTexts.count == 10)
        #expect(Set(s.recentCodingTexts) == Set((4..<14).map { "excerpt \($0)" }))
        #expect(s.recentCodingTexts.first == "excerpt 13")
    }

    @Test func mergedCodesHaveNoSnapshot() throws {
        let (p, _) = try makeProject()
        let a = code(p, "A", "a")
        let b = code(p, "B", "b")
        a.mergedIntoCodeID = b.id
        try ctx.save()
        #expect(CodeSnapshot.make(a) == nil)
        #expect(CodeSnapshot.make(b) != nil)
    }

    @Test func fixtureSnapshotsExcludeMergedCodes() throws {
        let project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        let a = try #require(project.codes.first { $0.name == "AI trust" })
        let b = try #require(project.codes.first { $0.name == "Trust in AI" })
        a.mergedIntoCodeID = b.id
        try ctx.save()
        let snaps = project.codes.compactMap(CodeSnapshot.make)
        #expect(snaps.count == 19)
        #expect(!snaps.contains { $0.id == a.id })
        #expect(snaps.allSatisfy { $0.recentCodingTexts.count <= 10 })
    }

    @Test func codeVectorIsTheMeanOfDefinitionAndCodingVectors() async throws {
        let provider = HashingEmbeddingProvider(dimension: 128)
        let index = CodeVectorIndex(provider: provider)
        let snap = CodeSnapshot(id: UUID(), definition: "spreadsheet", recentCodingTexts: ["timeout", "timeout"])
        await index.rebuild([snap])
        // Expected vector: mean of the three embeddings.
        let expected = try #require(VectorMath.mean([
            try provider.embed("spreadsheet"), try provider.embed("timeout"), try provider.embed("timeout"),
        ]))
        let match = try #require(await index.nearest(to: expected, limit: 1).first)
        #expect(match.codeID == snap.id)
        #expect(abs(match.score - 1) < 1e-5)
    }

    @Test func nearestOrdersByCosineAndHonorsLimitAndExclusions() async throws {
        let index = CodeVectorIndex(provider: HashingEmbeddingProvider())
        let spreadsheet = CodeSnapshot(id: UUID(), definition: "spreadsheet templates formulas", recentCodingTexts: [])
        let policy = CodeSnapshot(id: UUID(), definition: "college policy rules", recentCodingTexts: [])
        let anxiety = CodeSnapshot(id: UUID(), definition: "student anxiety nervous math", recentCodingTexts: [])
        await index.rebuild([spreadsheet, policy, anxiety])
        #expect(await index.count == 3)

        let all = try await index.nearest(toText: "nervous students and spreadsheet formulas", limit: 12)
        #expect(all.count == 3)
        #expect(all.map(\.score) == all.map(\.score).sorted(by: >))
        #expect(all.last?.codeID == policy.id)

        let top = try await index.nearest(toText: "spreadsheet templates", limit: 1)
        #expect(top.map(\.codeID) == [spreadsheet.id])

        let excluded = try await index.nearest(toText: "spreadsheet templates", limit: 1, excluding: [spreadsheet.id])
        #expect(excluded.first?.codeID != spreadsheet.id)

        // Updating and removing a code changes the results.
        await index.remove(spreadsheet.id)
        #expect(await index.count == 2)
        await index.update(CodeSnapshot(id: policy.id, definition: "spreadsheet templates", recentCodingTexts: []))
        #expect(try await index.nearest(toText: "spreadsheet templates", limit: 1).first?.codeID == policy.id)
    }

    @Test func rebuildDropsCodesNotInTheSnapshotList() async throws {
        let index = CodeVectorIndex(provider: HashingEmbeddingProvider())
        let a = CodeSnapshot(id: UUID(), definition: "alpha", recentCodingTexts: [])
        let b = CodeSnapshot(id: UUID(), definition: "beta", recentCodingTexts: [])
        await index.rebuild([a, b])
        await index.rebuild([b])
        #expect(await index.count == 1)
        #expect(await index.nearest(to: try HashingEmbeddingProvider().embed("alpha"), limit: 5).map(\.codeID) == [b.id])
    }

    @Test(
        .tags(.onDevice),
        .enabled(if: NLContextualEmbedding(language: .english)?.hasAvailableAssets == true,
            "NLContextualEmbedding assets are not installed"))
    func contextualEmbeddingProducesComparableVectors() throws {
        let p = try ContextualEmbeddingProvider()
        let a = try p.embed("Students are nervous about math.")
        let b = try p.embed("Learners feel anxious about statistics.")
        let c = try p.embed("The college bought new spreadsheet licenses.")
        #expect(a.count == b.count && !a.isEmpty)
        #expect(VectorMath.cosine(a, b) > VectorMath.cosine(a, c) - 0.2)
    }
}
