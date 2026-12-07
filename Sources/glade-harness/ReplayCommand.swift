import ArgumentParser
import Foundation
import GladeAssistant
import GladeCodebook
import GladeEmbeddings
import GladeModels
import GladeStore
import GladeTestSupport

struct ReplayCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "replay",
        abstract: "Load a fixture, apply a scripted merge or redefinition, and run the assistant on the group.")

    @Option(help: "Fixture project JSON.") var fixture: String = FixturePaths.sampleProject.path
    @Option(help: "Model: mock, ondevice, or outside.") var model: ModelOption = .mock
    @Option(help: "Code whose group to review (default: the first queued group).") var code: String?
    @Option(help: "Redefine --code with this definition before running.") var redefine: String?
    @Option(help: "Merge this code into --into (comma-separated for several).") var merge: String?
    @Option(help: "Merge target.") var into: String?
    @Option(help: "Outside model base URL (with --model outside).") var outsideURL: String?
    @Option(help: "Outside model name (with --model outside).") var outsideModel: String?
    @Option(help: "Outside model policy for the fixture project.") var policy: String?
    @Option(help: "Outside model request timeout in seconds.") var timeout: Double = 60
    @Option(help: "Write the run's summary as JSON to this path.") var json: String?

    struct Report: Encodable {
        var fixture: String
        var code: String
        var model: String
        var queued: Int
        var annotated: Int
        var declined: Int
        var refusals: Int
        var stopReason: String
        var seconds: Double
        var stillFits: Int
        var noLongerFits: Int
        var modelDeclined: Int
    }

    @MainActor
    func run() async throws {
        let controller = PersistenceController.inMemory()
        PolicyRegistry.shared.register(controller: controller)
        let project = try FixtureLoader.load(URL(filePath: fixture), into: controller)
        if model == .outside { project.modelPolicy = ModelPolicy(rawValue: policy ?? "") ?? .outsideModelAllowed }
        if let policy, let p = ModelPolicy(rawValue: policy) { project.modelPolicy = p }
        try controller.viewContext.save()
        let ctx = EditContext(controller: controller, context: controller.viewContext, coderID: "harness")

        func find(_ name: String) throws -> Code {
            guard let c = project.activeCodes.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            else { throw HarnessError.message("No code named \"\(name)\".") }
            return c
        }

        if let merge, let into {
            let sources = try merge.split(separator: ",").map { try find($0.trimmingCharacters(in: .whitespaces)) }
            let target = try find(into)
            let affected = sources.reduce(0) { $0 + $1.codings.count }
            let (_, t) = try time { try MergeService(ctx).merge(sources, into: target) }
            print("merge: \(sources.map(\.name).joined(separator: ", ")) -> \(target.name)")
            print("  codings affected: \(affected), now on target: \(target.codings.count), time: \(fmt(t))")
            print("  model calls: 0, items queued by merge: 0")
            if redefine == nil, code == nil { return }
        }

        if let redefine {
            guard let name = code else { throw HarnessError.message("--redefine needs --code.") }
            try RedefinitionService(ctx).redefine(try find(name), to: redefine, clarificationOnly: false)
        }

        let queue = ReviewQueue(ctx)
        let groups = queue.groups(in: project)
        let group: ReviewQueue.Group
        if let name = code {
            let c = try find(name)
            guard let g = groups.first(where: { $0.code == c }) else {
                throw HarnessError.message("\"\(name)\" has no queued codings.")
            }
            group = g
        } else {
            guard let g = groups.first else {
                print("review queue is empty")
                return
            }
            group = g
        }

        let index = CodeVectorIndex(provider: HashingEmbeddingProvider())
        await index.rebuild(project.codes.compactMap(CodeSnapshot.make))
        let provider = try makeProvider(model, outsideURL: outsideURL, outsideModel: outsideModel, timeout: timeout)
        let pipeline = RedefinitionPipeline(ctx: ctx, provider: provider, index: index)
        let summary = await pipeline.run(code: group.code)

        print("replay: group \"\(group.code.name)\" (revision \(group.code.definitionRevision))")
        print("  items queued:     \(summary.queued)")
        print("  items annotated:  \(summary.annotated)")
        print("  modelDeclined:    \(summary.declined) (refusals: \(summary.refusals))")
        print("  stop reason:      \(summary.stopReason)")
        print("  model:            \(summary.model)")
        print("  time taken:       \(fmt(summary.seconds))")
        var counts: [ProposalVerdict: Int] = [:]
        for c in group.items { if let p = ReviewQueue.currentSuggestion(for: c) { counts[p.verdict, default: 0] += 1 } }
        print(
            "  verdicts:         stillFits=\(counts[.stillFits] ?? 0) noLongerFits=\(counts[.noLongerFits] ?? 0) "
                + "modelDeclined=\(counts[.modelDeclined] ?? 0)")
        try writeReport(
            Report(
                fixture: URL(filePath: fixture).lastPathComponent, code: group.code.name, model: summary.model,
                queued: summary.queued, annotated: summary.annotated, declined: summary.declined,
                refusals: summary.refusals, stopReason: summary.stopReason, seconds: summary.seconds,
                stillFits: counts[.stillFits] ?? 0, noLongerFits: counts[.noLongerFits] ?? 0,
                modelDeclined: counts[.modelDeclined] ?? 0),
            command: "replay", to: json)
    }
}
