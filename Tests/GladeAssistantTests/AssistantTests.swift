import CoreData
import Foundation
import FoundationModels
@testable import GladeAssistant
import GladeCodebook
import GladeEmbeddings
import GladeModels
import GladeStore
import GladeTestSupport
import Testing

@MainActor
final class AssistantWorld {
    static let secretNote = "ZEBRA-7731 private remark: the participant is my neighbour"

    let controller = TestStores.make()
    let project: Project
    let workarounds: Code
    var ctx: NSManagedObjectContext { controller.viewContext }
    var edit: EditContext { EditContext(controller: controller, context: ctx, coderID: "coder-b") }

    init() throws {
        project = try FixtureLoader.load(FixturePaths.sampleProject, into: controller)
        workarounds = try #require(project.codes.first { $0.name == "Workarounds" })
        // A distinctive note on the excerpt of every queued coding.
        for c in ReviewQueue(edit).items(in: project) {
            try NoteService(edit).create(on: c.turn!, range: c.range, body: Self.secretNote)
        }
    }

    var noteBodies: [String] { ctx.fetchAll(Note.self).map(\.body) }

    func pipeline(_ mock: MockLanguageModel, index: CodeVectorIndex? = nil) -> RedefinitionPipeline {
        RedefinitionPipeline(ctx: edit, provider: ModelProvider(override: mock, name: "mock"), index: index)
    }

    var queued: [Coding] { ReviewQueue(edit).items(in: project).filter { $0.code == workarounds } }
    var proposals: [Proposal] { ctx.fetchAll(Proposal.self) }
    var runLogs: [AgentRunLog] { ctx.fetchAll(AgentRunLog.self) }

    func index() async -> CodeVectorIndex {
        let index = CodeVectorIndex(provider: HashingEmbeddingProvider())
        await index.rebuild(project.codes.compactMap(CodeSnapshot.make))
        return index
    }
}

/// The key the prompt's shortlist gives to the code named `name`, if listed.
func key(for name: String, in prompt: String) -> String? {
    for line in prompt.split(separator: "\n") {
        if let m = line.firstMatch(of: #/^(c\d{1,2}) = (.+?): /#), m.2 == name { return String(m.1) }
    }
    return nil
}

func shortlistKeys(in prompt: String) -> [String] {
    prompt.split(separator: "\n").compactMap { line in line.firstMatch(of: #/^(c\d{1,2}) = /#).map { String($0.1) } }
}

let stillFits = MockReply.value(RedefinitionVerdict(verdict: .stillFits, reason: "Still about tool limits."))

@MainActor
@Suite("Redefinition pipeline")
struct RedefinitionPipelineTests {
    @Test func promptsNeverContainNoteText() async throws {
        let w = try AssistantWorld()
        #expect(w.noteBodies.count == 16 + 8)
        let mock = MockLanguageModel(script: MockScript(sequence: [stillFits]))
        let summary = await w.pipeline(mock, index: await w.index()).run(code: w.workarounds)
        #expect(summary.annotated == 16)
        let requests = mock.script.requests
        #expect(requests.count == 16)
        for r in requests {
            for body in w.noteBodies {
                #expect(!r.prompt.contains(body))
                #expect(!r.instructions.contains(body))
            }
            #expect(!r.prompt.contains("ZEBRA"))
        }
    }

    @Test func promptHasDefinitionsExcerptNeighboursAndAShortlistOfKeys() async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel(script: MockScript(sequence: [stillFits]))
        _ = await w.pipeline(mock).run(code: w.workarounds)
        let change = try #require(w.project.changes.first { $0.codeID == w.workarounds.id })
        let first = try #require(mock.script.requests.first)
        #expect(first.instructions == Instructions.redefinition)
        #expect(first.schemaName == "RedefinitionVerdict")
        #expect(first.prompt.contains(change.oldDefinition))
        #expect(first.prompt.contains(change.newDefinition))
        #expect(first.prompt.contains("PREVIOUS TURN") || first.prompt.contains("NEXT TURN"))
        for r in mock.script.requests {
            let keys = shortlistKeys(in: r.prompt)
            #expect(!keys.isEmpty && keys.count <= 12)
            #expect(Set(keys).count == keys.count)
            // The code under review is not on its own shortlist; codes are named by key, not ID.
            #expect(key(for: "Workarounds", in: r.prompt) == nil)
            for code in w.project.codes { #expect(!r.prompt.contains(code.id!.uuidString)) }
        }
        // Every queued excerpt was sent once.
        let excerpts = w.proposals.compactMap(\.coding).map { ($0.turn!.text as NSString).substring(with: $0.range) }
        #expect(excerpts.count == 16)
        for e in excerpts { #expect(mock.script.requests.contains { $0.prompt.contains("CODED EXCERPT: " + e) }) }
    }

    @Test func mergedCodesAreNotShortlisted() async throws {
        let w = try AssistantWorld()
        let aiTrust = try #require(w.project.codes.first { $0.name == "AI trust" })
        aiTrust.mergedIntoCodeID = w.project.codes.first { $0.name == "Trust in AI" }?.id
        let mock = MockLanguageModel(script: MockScript(sequence: [stillFits]))
        _ = await w.pipeline(mock, index: await w.index()).run(code: w.workarounds)
        #expect(mock.script.requests.allSatisfy { key(for: "AI trust", in: $0.prompt) == nil })
    }

    @Test func validVerdictsBecomeProposalsWithMappedCodes() async throws {
        let w = try AssistantWorld()
        let policy = try #require(w.project.codes.first { $0.name == "Policy friction" })
        let mock = MockLanguageModel { req in
            guard let k = key(for: "Policy friction", in: req.prompt) else { return stillFits }
            return .value(RedefinitionVerdict(verdict: .noLongerFits, suggestedCodeKey: k, reason: "About policy."))
        }
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        #expect(summary.annotated == 16 && summary.declined == 0 && summary.stopReason == "completed")
        #expect(w.proposals.count == 16)
        for p in w.proposals {
            #expect(p.forRevision == 1)
            #expect(p.createdByCoderID == "coder-b")
            #expect(p.verdict == .noLongerFits)
            #expect(p.suggestedCodeID == policy.id)
            #expect(p.reason == "About policy.")
            #expect(p.objectID.persistentStore === w.controller.privateStore)
        }
        // Proposals do not decide anything: every item is still queued.
        #expect(w.queued.count == 16)
    }

    @Test(arguments: ["c99", "c0", "Policy friction", "d1"])
    func unknownKeyIsRetriedOnceThenModelDeclined(_ badKey: String) async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel { _ in
            .value(RedefinitionVerdict(verdict: .noLongerFits, suggestedCodeKey: badKey, reason: "r"))
        }
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 32)
        #expect(summary.declined == 16 && summary.annotated == 16)
        #expect(w.proposals.allSatisfy { $0.verdict == .modelDeclined && $0.suggestedCodeID == nil })
    }

    @Test func overlongReasonIsRetriedOnceThenModelDeclined() async throws {
        let w = try AssistantWorld()
        let long = String(repeating: "x", count: 201)
        let mock = MockLanguageModel { _ in .value(RedefinitionVerdict(verdict: .stillFits, reason: long)) }
        _ = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 32)
        #expect(w.proposals.count == 16)
        #expect(w.proposals.allSatisfy { $0.verdict == .modelDeclined })
    }

    @Test func reasonOfExactly200CharactersIsAccepted() async throws {
        let w = try AssistantWorld()
        let reason = String(repeating: "y", count: 200)
        let mock = MockLanguageModel { _ in .value(RedefinitionVerdict(verdict: .stillFits, reason: reason)) }
        _ = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 16)
        #expect(w.proposals.allSatisfy { $0.verdict == .stillFits })
    }

    @Test func invalidThenValidReplySucceeds() async throws {
        let w = try AssistantWorld()
        let counter = Counter()
        let mock = MockLanguageModel { _ in
            counter.next() % 2 == 0 ? .text("not json at all") : stillFits
        }
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 32)
        #expect(summary.declined == 0)
        #expect(w.proposals.allSatisfy { $0.verdict == .stillFits })
    }

    @Test(arguments: [MockReply.refusal, .guardrailViolation])
    func refusalAndGuardrailBecomeModelDeclinedWithoutRetry(_ reply: MockReply) async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel { _ in reply }
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 16)
        #expect(summary.declined == 16)
        #expect(summary.stopReason == "completed")
        #expect(w.proposals.count == 16)
        #expect(w.proposals.allSatisfy { $0.verdict == .modelDeclined && $0.reason.isEmpty })
    }

    @Test(arguments: [MockReply.timeout, .contextSizeExceeded])
    func otherErrorsStopTheRunAndLeaveTheRestWithoutSuggestions(_ failure: MockReply) async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel(script: MockScript(sequence: [stillFits, stillFits, stillFits, failure]))
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        #expect(mock.script.requests.count == 4)
        #expect(summary.annotated == 3)
        #expect(summary.stopReason != "completed")
        #expect(w.proposals.count == 3)
        let withoutSuggestion = w.queued.filter { ReviewQueue.currentSuggestion(for: $0) == nil }
        #expect(withoutSuggestion.count == 13)
        #expect(w.queued.count == 16)  // everything stays in the queue

        let log = try #require(w.runLogs.first)
        #expect(w.runLogs.count == 1)
        #expect(log.itemsAnnotated == 3)
        #expect(log.stopReason == summary.stopReason)
        #expect(log.stopReason.contains(failure.isTimeout ? "timeout" : "context"))

        // A second run asks only about the items without a suggestion.
        let again = MockLanguageModel(script: MockScript(sequence: [stillFits]))
        let second = await w.pipeline(again).run(code: w.workarounds)
        #expect(again.script.requests.count == 13)
        #expect(second.queued == 13)
        #expect(w.proposals.count == 16)
        #expect(w.runLogs.count == 2)
    }

    @Test func agentRunLogRecordsACompletedRunInTheLocalStore() async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel { req in
            req.prompt.contains("GPU") ? .refusal : stillFits
        }
        let before = Date()
        let summary = await w.pipeline(mock).run(code: w.workarounds)
        let log = try #require(w.runLogs.first)
        #expect(log.objectID.persistentStore === w.controller.localStore)
        #expect(log.codeID == w.workarounds.id)
        #expect(log.revision == 1)
        #expect(log.model == "mock")
        #expect(log.itemsAnnotated == 16)
        #expect(log.itemsAnnotated == Int64(summary.annotated))
        #expect(log.stopReason == "completed")
        #expect((log.startedAt ?? .distantPast) >= before.addingTimeInterval(-1))
        #expect((log.endedAt ?? .distantPast) >= (log.startedAt ?? .distantFuture))
    }

    @Test func cancellingTheRunStopsIt() async throws {
        let w = try AssistantWorld()
        let mock = MockLanguageModel { _ in .delayed(seconds: 30, stillFits) }
        let pipeline = w.pipeline(mock)
        let task = Task { await pipeline.run(code: w.workarounds) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let summary = await task.value
        #expect(summary.stopReason == "cancelled")
        #expect(w.proposals.isEmpty)
        #expect(w.queued.count == 16)
    }
}

extension MockReply {
    var isTimeout: Bool { if case .timeout = self { true } else { false } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}

@MainActor
@Suite("Code suggestions")
struct SuggestionServiceTests {
    func target(_ w: AssistantWorld) throws -> (SpeakerTurn, NSRange) {
        let coding = try #require(w.queued.first)
        return (coding.turn!, coding.range)
    }

    @Test func dropsKeysOutsideTheShortlistAndDuplicates() async throws {
        let w = try AssistantWorld()
        let index = await w.index()
        let (turn, range) = try target(w)
        let mock = MockLanguageModel { req in
            let keys = shortlistKeys(in: req.prompt)
            return .value(CodeSuggestions(items: [
                .init(codeKey: "c99", reason: "not listed"),
                .init(codeKey: keys[1], reason: "second"),
                .init(codeKey: keys[1], reason: "again"),
                .init(codeKey: "C1", reason: "upper case of a listed key"),
            ]))
        }
        let service = SuggestionService(provider: ModelProvider(override: mock, name: "mock"), index: index)
        let out = try await service.suggest(turn: turn, range: range)
        let prompt = try #require(mock.script.requests.first?.prompt)
        let keys = shortlistKeys(in: prompt)
        #expect(keys.count <= 12)
        #expect(out.count == 2)
        #expect(out.map(\.reason) == ["second", "upper case of a listed key"])
        let shortlistNames = Set(keys.compactMap { k in w.project.codes.first { key(for: $0.name, in: prompt) == k }?.name })
        #expect(out.allSatisfy { shortlistNames.contains($0.code.name) })
        #expect(mock.script.requests.first?.schemaName == "CodeSuggestions")
        #expect(mock.script.requests.first?.instructions == Instructions.suggestion)
        // Suggestions are never applied: no coding was created.
        #expect(w.ctx.fetchAll(Coding.self).count == 151)
    }

    @Test func capsAtThreeAndTrimsReasons() throws {
        let w = try AssistantWorld()
        let codes = w.project.activeCodes
        let shortlist = Shortlist(codes: codes)
        #expect(shortlist.entries.count == 12)
        let long = String(repeating: "r", count: 300)
        let s = CodeSuggestions(items: ["c1", "c2", "c13", "c3", "c4", "c5"].map { .init(codeKey: $0, reason: long) })
        let out = SuggestionService.validate(s, shortlist: shortlist)
        #expect(out.map(\.code) == [codes[0], codes[1], codes[2]])
        #expect(out.allSatisfy { $0.reason.count == 120 })
    }

    @Test func promptHasNoNoteTextAndOnlySharedText() async throws {
        let w = try AssistantWorld()
        let (turn, range) = try target(w)
        let mock = MockLanguageModel { _ in .value(CodeSuggestions(items: [])) }
        let service = SuggestionService(provider: ModelProvider(override: mock, name: "mock"), index: await w.index())
        #expect(try await service.suggest(turn: turn, range: range).isEmpty)
        let prompt = try #require(mock.script.requests.first?.prompt)
        #expect(prompt.contains((turn.text as NSString).substring(with: range)))
        for body in w.noteBodies { #expect(!prompt.contains(body)) }
    }

    @Test func failedRequestThrowsAndCreatesNothing() async throws {
        let w = try AssistantWorld()
        let (turn, range) = try target(w)
        let counts = (w.ctx.fetchAll(Coding.self).count, w.proposals.count)
        for reply in [MockReply.refusal, .timeout, .text("garbage")] {
            let mock = MockLanguageModel { _ in reply }
            let service = SuggestionService(provider: ModelProvider(override: mock, name: "mock"), index: nil)
            await #expect(throws: SuggestionService.SuggestionError.self) {
                _ = try await service.suggest(turn: turn, range: range)
            }
        }
        #expect((w.ctx.fetchAll(Coding.self).count, w.proposals.count) == counts)
    }
}

@Suite("Instructions")
struct InstructionsTests {
    @Test func redefinitionInstructionsFollowTheDesignRules() {
        let i = Instructions.redefinition
        #expect(i.contains("OLD") && i.contains("NEW"))
        #expect(i.contains("unsure"))
        #expect(i.contains("Never use a key that is not in the shortlist"))
        #expect(i.contains("10 words"))
        #expect(i.contains("200 characters"))
    }

    @Test func suggestionInstructionsFollowTheDesignRules() {
        let i = Instructions.suggestion
        #expect(i.contains("Never use a key that is not in the shortlist"))
        #expect(i.contains("120"))
        #expect(i.contains("three"))
        #expect(Instructions.shortlistSize == 12)
    }
}
