import Foundation
import FoundationModels
import GladeModels

/// What the mock saw for one request.
public struct MockRequest: Sendable {
    public let instructions: String
    public let prompt: String
    /// The schema title (the Generable type name), if structured output was requested.
    public let schemaName: String?
}

/// A scripted reply, or a simulated failure.
public indirect enum MockReply: Sendable {
    case text(String)
    case refusal
    case guardrailViolation
    case timeout
    case contextSizeExceeded
    case delayed(seconds: Double, MockReply)

    /// Encodes a Generable value as the JSON the model would produce.
    public static func value(_ v: some ConvertibleToGeneratedContent) -> MockReply {
        .text(v.generatedContent.jsonString)
    }
}

/// Scripted behavior shared by every executor created for one mock model.
public final class MockScript: Sendable {
    public typealias Responder = @Sendable (MockRequest) -> MockReply

    private let lock = NSLock()
    nonisolated(unsafe) private var responder: Responder
    nonisolated(unsafe) private var _requests: [MockRequest] = []

    public init(_ responder: @escaping Responder) { self.responder = responder }

    /// Replies with each item of `replies` in turn, repeating the last.
    public convenience init(sequence replies: [MockReply]) {
        let counter = Counter()
        self.init { _ in
            let i = counter.next()
            return replies[min(i, replies.count - 1)]
        }
    }

    public var requests: [MockRequest] { lock.withLock { _requests } }

    public func setResponder(_ r: @escaping Responder) { lock.withLock { responder = r } }

    func handle(_ req: MockRequest) -> MockReply {
        lock.withLock {
            _requests.append(req)
            return responder(req)
        }
    }
}

final class Counter: Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var value = 0
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}

/// Executors are created by the framework from a Hashable configuration, so the
/// mock keeps scripts in a registry keyed by ID.
final class MockRegistry: Sendable {
    static let shared = MockRegistry()
    private let lock = NSLock()
    nonisolated(unsafe) private var scripts: [UUID: MockScript] = [:]
    func register(_ s: MockScript) -> UUID {
        let id = UUID()
        lock.withLock { scripts[id] = s }
        return id
    }
    func script(_ id: UUID) -> MockScript? { lock.withLock { scripts[id] } }
}

/// A `LanguageModel` test double. Returns scripted outputs and simulates
/// `refusal`, `guardrailViolation`, `timeout`, and `contextSizeExceeded`, so the
/// harness and unit tests run without Apple Intelligence.
public struct MockLanguageModel: LanguageModel {
    public typealias Executor = MockLanguageModelExecutor

    public let script: MockScript
    let scriptID: UUID

    public init(script: MockScript) {
        self.script = script
        self.scriptID = MockRegistry.shared.register(script)
    }

    public init(_ responder: @escaping MockScript.Responder) {
        self.init(script: MockScript(responder))
    }

    public var capabilities: LanguageModelCapabilities { .init([.guidedGeneration]) }
    public var executorConfiguration: MockLanguageModelExecutor.Configuration { .init(scriptID: scriptID) }
}

public struct MockLanguageModelExecutor: LanguageModelExecutor {
    public struct Configuration: Hashable, Sendable { let scriptID: UUID }
    public typealias Model = MockLanguageModel

    let configuration: Configuration

    public init(configuration: Configuration) throws { self.configuration = configuration }

    public func respond(
        to request: LanguageModelExecutorGenerationRequest, model: MockLanguageModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        guard let script = MockRegistry.shared.script(configuration.scriptID) else {
            throw LanguageModelError.timeout(.init(debugDescription: "mock script missing"))
        }
        var instructions = ""
        var prompt = ""
        for entry in request.transcript {
            switch entry {
            case .instructions(let i): instructions = Self.text(i.segments)
            case .prompt(let p): prompt = Self.text(p.segments)
            default: break
            }
        }
        let schemaName = request.schema.flatMap { s -> String? in
            guard let data = try? JSONEncoder().encode(s),
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            return obj["title"] as? String
        }
        let reply = script.handle(.init(instructions: instructions, prompt: prompt, schemaName: schemaName))
        try await play(reply, channel)
    }

    private func play(_ reply: MockReply, _ channel: LanguageModelExecutorGenerationChannel) async throws {
        switch reply {
        case .text(let t):
            await channel.send(.response(action: .appendText(t, tokenCount: max(1, t.count / 4))))
        case .refusal:
            throw LanguageModelError.refusal(.init(explanation: "mock refusal", debugDescription: "mock refusal"))
        case .guardrailViolation:
            throw LanguageModelError.guardrailViolation(.init(debugDescription: "mock guardrail"))
        case .timeout:
            throw LanguageModelError.timeout(.init(debugDescription: "mock timeout"))
        case .contextSizeExceeded:
            throw LanguageModelError.contextSizeExceeded(
                .init(contextSize: 4096, tokenCount: 5000, debugDescription: "mock overflow"))
        case .delayed(let s, let inner):
            try await Task.sleep(for: .seconds(s))
            try await play(inner, channel)
        }
    }

    static func text(_ segments: [Transcript.Segment]) -> String {
        segments.compactMap { if case .text(let t) = $0 { t.content } else { nil } }.joined(separator: "\n")
    }
}
