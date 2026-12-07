import ArgumentParser
import Foundation
import GladeEmbeddings
import GladeStore
import GladeTestSupport

/// Check S3: for coded excerpts, is the correct code in the 12-code shortlist?
/// Each excerpt is held out of its code's vector to avoid leakage.
struct EmbeddingCheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "embedding-check",
        abstract: "Check S3: shortlist recall of NLContextualEmbedding on coded fixture excerpts.")

    @Option(help: "Fixture project JSON.") var fixture: String = FixturePaths.sampleProject.path
    @Option(help: "Number of coded excerpts to test.") var count = 50
    @ArgumentParser.Flag(help: "Use the hashing embedding instead (baseline).") var hashing = false
    @Option(help: "Write each excerpt's rank as JSON to this path.") var json: String?

    /// Rank of the correct code (1 = nearest) for one held-out excerpt; nil if not ranked.
    struct Row: Encodable {
        var codingID: String
        var code: String
        var rank: Int?
    }

    struct Report: Encodable {
        var fixture: String
        var embedding: String
        var codeCount: Int
        var shortlistSize: Int
        var rows: [Row]
    }

    @MainActor
    func run() async throws {
        let controller = PersistenceController.inMemory()
        let project = try FixtureLoader.load(URL(filePath: fixture), into: controller)
        let provider: any EmbeddingProvider
        if hashing {
            provider = HashingEmbeddingProvider()
        } else {
            let p = try ContextualEmbeddingProvider()
            guard p.hasAssets else { throw HarnessError.message("NLContextualEmbedding assets are not installed.") }
            provider = p
        }
        // Deterministic sample: every k-th distinct (code, text) coding.
        var seen: Set<String> = []
        let codings = project.codes.flatMap(\.codings)
            .sorted { ($0.id?.uuidString ?? "") < ($1.id?.uuidString ?? "") }
            .filter { seen.insert("\($0.code?.id?.uuidString ?? "")|\($0.quotedText)").inserted }
        let step = max(1, codings.count / count)
        let sample = Array(stride(from: 0, to: codings.count, by: step).map { codings[$0] }.prefix(count))

        var hits = 0
        var ranks: [Int] = []
        var rows: [Row] = []
        let start = Date()
        for c in sample {
            guard let codeID = c.code?.id else { continue }
            var row = Row(codingID: c.id?.uuidString ?? "", code: c.code?.name ?? "", rank: nil)
            defer { rows.append(row) }
            // Snapshots that exclude this excerpt's text.
            let snapshots = project.codes.compactMap(CodeSnapshot.make).map { s in
                CodeSnapshot(
                    id: s.id, definition: s.definition,
                    recentCodingTexts: s.recentCodingTexts.filter { $0 != c.quotedText })
            }
            let index = CodeVectorIndex(provider: provider)
            await index.rebuild(snapshots)
            let all = try await index.nearest(toText: c.quotedText, limit: 100)
            if let r = all.firstIndex(where: { $0.codeID == codeID }) {
                ranks.append(r + 1)
                row.rank = r + 1
                if r < 12 { hits += 1 }
            }
        }
        let median = ranks.sorted()[ranks.count / 2]
        try writeReport(
            Report(fixture: URL(filePath: fixture).lastPathComponent, embedding: provider.modelID,
                codeCount: project.activeCodes.count, shortlistSize: 12, rows: rows),
            command: "embedding-check", to: json)
        print("embedding-check (S3): \(provider.modelID)")
        print("  correct code in 12-code shortlist: \(hits)/\(sample.count)  (pass at >= \(Int(Double(sample.count) * 0.8)))")
        print("  median rank of correct code: \(median) of \(project.activeCodes.count) codes")
        print("  time: \(fmt(Date().timeIntervalSince(start)))")
    }
}
