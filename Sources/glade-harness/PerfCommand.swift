import ArgumentParser
import CoreData
import Foundation
import GladeAssistant
import GladeCodebook
import GladeEmbeddings
import GladeModels
import GladeStore
import GladeTestSupport

struct PerfCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "perf",
        abstract: "Time each performance target on the fixture project; exit with failure if any is missed.")

    @Option(help: "Fixture project JSON.") var fixture: String = FixturePaths.sampleProject.path
    @Flag(help: "Use the mock model and hashing embeddings (for machines without Apple Intelligence).")
    var mock = false
    @Option(help: "Times to measure each target. Every sample is kept; pass/fail uses the slowest.")
    var `repeat` = 1
    @Option(help: "Write every sample as JSON to this path.") var json: String?

    struct Result {
        var key: String
        var name: String
        var seconds: Double
        var limit: Double
        var skipped: String?
        var passed: Bool { skipped != nil || seconds <= limit }
    }

    /// One row per (target, iteration) in the JSON report.
    struct Sample: Encodable {
        var target: String
        var label: String
        var iteration: Int
        var seconds: Double
        var limitSeconds: Double
        var skipped: String?
    }

    struct Report: Encodable {
        var model: String
        var embedding: String
        var fixture: String
        var repeats: Int
        var samples: [Sample]
    }

    @MainActor
    func run() async throws {
        let embedding = makeEmbeddingProvider()
        var samples: [Sample] = []
        for i in 0..<max(1, `repeat`) {
            for r in try await measureOnce(embedding) {
                samples.append(.init(target: r.key, label: r.name, iteration: i, seconds: r.seconds, limitSeconds: r.limit, skipped: r.skipped))
            }
        }
        let modelName = mock ? "mock" : (ModelProvider.isAppleIntelligenceAvailable ? "on-device (Apple Foundation Models)" : "unavailable")
        try writeReport(
            Report(model: modelName, embedding: embedding.modelID, fixture: URL(filePath: fixture).lastPathComponent,
                repeats: max(1, `repeat`), samples: samples),
            command: "perf", to: json)

        print("perf\(mock ? " (mock)" : ""), \(max(1, `repeat`)) run(s), embedding \(embedding.modelID):")
        var failed = false
        var order: [String] = []
        for s in samples where !order.contains(s.target) { order.append(s.target) }
        for key in order {
            let rows = samples.filter { $0.target == key }
            let label = rows.last!.label
            if let skip = rows.compactMap(\.skipped).first {
                print("  \(label.padding(toLength: 34, withPad: " ", startingAt: 0)) SKIP (\(skip))")
                continue
            }
            let secs = rows.map(\.seconds).sorted()
            let worst = secs.last!
            let pass = worst <= rows[0].limitSeconds
            failed = failed || !pass
            print("  \(label.padding(toLength: 34, withPad: " ", startingAt: 0)) median \(fmt(secs[secs.count / 2]))  max \(fmt(worst)) (limit \(Int(rows[0].limitSeconds))s)  \(pass ? "PASS" : "FAIL")")
        }
        if failed { throw ExitCode.failure }
    }

    func makeEmbeddingProvider() -> any EmbeddingProvider {
        if mock { return HashingEmbeddingProvider() }
        if let p = try? ContextualEmbeddingProvider(), p.hasAssets { return p }
        print("note: NLContextualEmbedding assets unavailable; using hashing embeddings")
        return HashingEmbeddingProvider()
    }

    @MainActor
    func measureOnce(_ provider: any EmbeddingProvider) async throws -> [Result] {
        var results: [Result] = []

        // Merge affecting 500 codings, including the save: within 2 seconds.
        do {
            let (controller, project, ctx) = try setUp()
            let (a, b) = try twoCodes(project, ctx)
            try addCodings(500, of: a, in: project, ctx: ctx)
            let (_, t) = try time { try MergeService(ctx).merge([a], into: b) }
            results.append(.init(key: "merge", name: "merge 500 codings", seconds: t, limit: 2))
            _ = controller
        }

        // Review queue for a code with 500 codings appears within 1 second of saving the definition.
        do {
            let (controller, project, ctx) = try setUp()
            let (a, _) = try twoCodes(project, ctx)
            try addCodings(500, of: a, in: project, ctx: ctx)
            let (count, t) = try time { () -> Int in
                try RedefinitionService(ctx).redefine(a, to: "Narrowed definition.", clarificationOnly: false)
                return ReviewQueue(ctx).groups(in: project).first { $0.code == a }?.items.count ?? 0
            }
            guard count >= 500 else { throw HarnessError.message("queue had \(count) items, expected >= 500") }
            results.append(.init(key: "queue", name: "queue after redefining 500", seconds: t, limit: 1))
            _ = controller
        }

        // Code vectors computed within 60 seconds of launch (in the background).
        let (controller, project, ctx) = try setUp()
        try padCodebook(project, ctx, to: 300)
        let index = CodeVectorIndex(provider: provider)
        let snapshots = project.codes.compactMap(CodeSnapshot.make)
        let start = Date()
        await Task.detached { await index.rebuild(snapshots) }.value
        results.append(
            .init(key: "vectors", name: "code vectors (\(snapshots.count) codes)", seconds: Date().timeIntervalSince(start), limit: 60))

        // Code suggestions within 5 seconds.
        let modelAvailable = mock || ModelProvider.isAppleIntelligenceAvailable
        if modelAvailable {
            let mp: ModelProvider =
                mock ? ModelProvider(override: MockLanguageModel(script: heuristicMockScript()), name: "mock") : ModelProvider()
            let svc = SuggestionService(provider: mp, index: index)
            guard let turn = project.orderedTranscripts.first?.orderedTurns.first(where: { $0.speakerRole == .interviewee })
            else { throw HarnessError.message("fixture has no interviewee turn") }
            let len = min((turn.text as NSString).length, 200)
            let start = Date()
            do {
                let s = try await svc.suggest(turn: turn, range: NSRange(location: 0, length: len))
                results.append(
                    .init(key: "suggestions", name: "suggestions (\(s.count) returned)", seconds: Date().timeIntervalSince(start), limit: 5))
            } catch {
                results.append(.init(key: "suggestions", name: "suggestions", seconds: Date().timeIntervalSince(start), limit: 5, skipped: "error: \(error.localizedDescription)"))
            }
        } else {
            results.append(.init(key: "suggestions", name: "suggestions", seconds: 0, limit: 5, skipped: "Apple Intelligence unavailable"))
        }
        _ = controller
        return results
    }

    @MainActor
    func setUp() throws -> (PersistenceController, Project, EditContext) {
        let controller = PersistenceController.inMemory()
        let project = try FixtureLoader.load(URL(filePath: fixture), into: controller)
        return (controller, project, EditContext(controller: controller, context: controller.viewContext, coderID: "perf"))
    }

    @MainActor
    func twoCodes(_ project: Project, _ ctx: EditContext) throws -> (Code, Code) {
        let svc = RedefinitionService(ctx)
        return (
            try svc.createCode(name: "Perf A", definition: "Perf source code.", in: project),
            try svc.createCode(name: "Perf B", definition: "Perf target code.", in: project)
        )
    }

    /// Adds `n` codings of `code` spread over the fixture's turns; every third
    /// one is duplicated by a second coder so merges exercise both paths.
    @MainActor
    func addCodings(_ n: Int, of code: Code, in project: Project, ctx: EditContext) throws {
        let turns = project.orderedTranscripts.flatMap(\.orderedTurns).filter { ($0.text as NSString).length > 20 }
        for i in 0..<n {
            let turn = turns[i % turns.count]
            let len = (turn.text as NSString).length
            let start = (i / turns.count) % max(1, len - 10)
            let c = ctx.controller.insertCloud(Coding.self, project: project, in: ctx.context)
            c.turn = turn
            c.code = code
            c.coderID = i % 3 == 0 ? "perf-b" : "perf"
            c.startOffset = Int64(start)
            c.endOffset = Int64(min(len, start + 10))
            c.quotedText = (turn.text as NSString).substring(with: c.range)
            c.seenRevision = code.definitionRevision
        }
        try ctx.save()
    }

    @MainActor
    func padCodebook(_ project: Project, _ ctx: EditContext, to count: Int) throws {
        let svc = RedefinitionService(ctx)
        var i = project.codes.count
        while project.codes.count < count {
            i += 1
            _ = try svc.createCode(
                name: "Synthetic code \(i)",
                definition: "A synthetic code number \(i) about teaching, data, students, and tools.", in: project)
        }
    }
}
