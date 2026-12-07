import Foundation
import FoundationModels
@testable import GladeModels
import GladeShared
import GladeStore
import Testing

/// A scripted HTTP server stand-in.
final class StubTransport: OutsideTransport, @unchecked Sendable {
    enum Reply {
        case http(Int, String, [String: String] = [:])
        case error(any Error)
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var _requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    var requests: [URLRequest] { lock.withLock { _requests } }
    var count: Int { requests.count }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            _requests.append(request)
            return replies.count > 1 ? replies.removeFirst() : replies[0]
        }
        switch reply {
        case .http(let status, let body, let headers):
            let r = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            return (Data(body.utf8), r)
        case .error(let e):
            throw e
        }
    }

    /// A chat completions body whose message content is `content`.
    static func chat(_ content: String) -> String {
        let obj: [String: Any] = [
            "choices": [["message": ["role": "assistant", "content": content]]],
            "usage": ["prompt_tokens": 10, "completion_tokens": 5],
        ]
        return String(data: try! JSONSerialization.data(withJSONObject: obj), encoding: .utf8)!
    }
}

final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Double] = []
    var values: [Double] { lock.withLock { _values } }
    func record(_ v: Double) { lock.withLock { _values.append(v) } }
}

/// Executor tests share process-global hooks (transport, sleep, API key, policy
/// registry), so they run one at a time.
@Suite("OpenAICompatibleExecutor", .serialized)
final class ExecutorTests {
    let sleeps = SleepRecorder()
    static let valid = #"{"verdict":"stillFits","reason":"Still about tool limits."}"#
    static let invalid = #"{"verdict":"maybe","reason":"unsure"}"#

    init() {
        let env = OutsideModelEnvironment.shared
        let sleeps = self.sleeps
        env.sleep = { s in sleeps.record(s) }
        env.apiKeyOverride = { _, _ in "test-key" }
        PolicyRegistry.shared.register { _ in .outsideModelAllowed }
    }

    deinit {
        OutsideModelEnvironment.shared.reset()
        PolicyRegistry.shared.register { _ in nil }
    }

    func install(_ replies: [StubTransport.Reply]) -> StubTransport {
        let t = StubTransport(replies)
        OutsideModelEnvironment.shared.transport = t
        return t
    }

    func policy(_ p: ModelPolicy) { PolicyRegistry.shared.register { _ in p } }

    func session(
        url: String = "https://models.example/v1", label: SharedText.Label = .transcript
    ) -> LanguageModelSession {
        let model = OpenAICompatibleModel(
            configuration: .init(baseURL: URL(string: url)!, modelName: "test-model", projectID: UUID(), label: label))
        return LanguageModelSession(model: model, instructions: "Decide whether it fits.")
    }

    func verdict(_ s: LanguageModelSession) async throws -> RedefinitionVerdict {
        try await s.respond(to: "Does it fit?", generating: RedefinitionVerdict.self).content
    }

    // MARK: Strict schemas

    /// Found against a real server (gemma via an OpenAI-compatible endpoint):
    /// under strict mode an absent optional comes back as null.
    @Test func nullOptionalFromStrictServerIsAcceptedFirstTime() async throws {
        let t = install([.http(200, StubTransport.chat(#"{"verdict":"stillFits","suggestedCodeKey":null,"reason":"ok"}"#))])
        policy(.outsideModelAllowed)
        let v = try await verdict(session())
        #expect(v.verdict == .stillFits)
        #expect(v.suggestedCodeKey == nil)
        #expect(t.count == 1)
        // The schema sent lists every property as required.
        let body = try JSONSerialization.jsonObject(with: t.requests[0].httpBody!) as! [String: Any]
        let schema = ((body["response_format"] as! [String: Any])["json_schema"] as! [String: Any])["schema"] as! [String: Any]
        #expect(Set(schema["required"] as! [String]) == ["verdict", "suggestedCodeKey", "reason"])
    }

    // MARK: Policy

    @Test func onDeviceOnlyRefusesBeforeAnyHTTPCall() async {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        policy(.onDeviceOnly)
        for label in [SharedText.Label.codebook, .transcript] {
            await #expect(throws: OutsideModelError.policyRefused(policy: .onDeviceOnly, label: label)) {
                _ = try await self.verdict(self.session(label: label))
            }
        }
        #expect(t.count == 0)
    }

    @Test func codebookOnlyRefusesTranscriptAndAllowsCodebook() async throws {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        policy(.codebookOnly)
        await #expect(throws: OutsideModelError.policyRefused(policy: .codebookOnly, label: .transcript)) {
            _ = try await self.verdict(self.session(label: .transcript))
        }
        #expect(t.count == 0)
        let v = try await verdict(session(label: .codebook))
        #expect(v.verdict == .stillFits)
        #expect(t.count == 1)
    }

    @Test func unknownProjectFailsClosed() async {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        PolicyRegistry.shared.register { _ in nil }
        await #expect(throws: OutsideModelError.self) { _ = try await self.verdict(self.session(label: .codebook)) }
        #expect(t.count == 0)
    }

    @Test func policyIsReReadBeforeEachRequest() async throws {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        let s = session()
        _ = try await verdict(s)
        policy(.onDeviceOnly)
        await #expect(throws: OutsideModelError.self) { _ = try await self.verdict(s) }
        #expect(t.count == 1)
    }

    // MARK: Request mapping

    @Test func requestCarriesSchemaKeyAndMessages() async throws {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        _ = try await verdict(session())
        let req = try #require(t.requests.first)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.absoluteString == "https://models.example/v1/chat/completions")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(req.timeoutInterval == 60)
        let body = try #require(req.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "test-model")
        let format = try #require(json["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        let spec = try #require(format["json_schema"] as? [String: Any])
        #expect(spec["name"] as? String == "RedefinitionVerdict")
        #expect(spec["schema"] is [String: Any])
        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.first?["role"] as? String == "system")
        #expect(messages.first?["content"] as? String == "Decide whether it fits.")
        #expect(messages.contains { $0["role"] as? String == "user" && ($0["content"] as? String)?.contains("Does it fit?") == true })
    }

    @Test func codeFencedRepliesAreAccepted() async throws {
        _ = install([.http(200, StubTransport.chat("```json\n" + Self.valid + "\n```"))])
        #expect(try await verdict(session()).reason == "Still about tool limits.")
    }

    // MARK: Schema validation and retry

    @Test func invalidReplyIsRetriedOnce() async throws {
        let t = install([.http(200, StubTransport.chat(Self.invalid)), .http(200, StubTransport.chat(Self.valid))])
        let v = try await verdict(session())
        #expect(v.verdict == .stillFits)
        #expect(t.count == 2)
    }

    @Test func twoInvalidRepliesFail() async {
        let t = install([.http(200, StubTransport.chat(Self.invalid))])
        await #expect {
            _ = try await self.verdict(self.session())
        } throws: { error in
            if case OutsideModelError.invalidReply = error { return true }
            return false
        }
        #expect(t.count == 2)
    }

    @Test func extraFieldIsInvalid() async {
        let t = install([.http(200, StubTransport.chat(#"{"verdict":"stillFits","reason":"r","note":"x"}"#))])
        await #expect(throws: (any Error).self) { _ = try await self.verdict(self.session()) }
        #expect(t.count == 2)
    }

    // MARK: Transport

    @Test func rateLimitIsRetriedOnceAfterRetryAfter() async throws {
        let t = install([.http(429, "slow down", ["Retry-After": "7"]), .http(200, StubTransport.chat(Self.valid))])
        _ = try await verdict(session())
        #expect(t.count == 2)
        #expect(sleeps.values == [7])
    }

    @Test func twoRateLimitsBecomeRateLimited() async {
        let t = install([.http(429, "slow down")])
        await #expect {
            _ = try await self.verdict(self.session())
        } throws: { error in
            if case LanguageModelError.rateLimited = error { return true }
            return false
        }
        #expect(t.count == 2)
        #expect(sleeps.values == [2])
    }

    @Test func serverErrorIsRetriedOnce() async throws {
        let t = install([.http(502, "bad gateway"), .http(200, StubTransport.chat(Self.valid))])
        _ = try await verdict(session())
        #expect(t.count == 2)
        #expect(sleeps.values == [2])
    }

    @Test func twoServerErrorsFail() async {
        let t = install([.http(503, "unavailable")])
        await #expect(throws: OutsideModelError.http(503)) { _ = try await self.verdict(self.session()) }
        #expect(t.count == 2)
    }

    @Test(arguments: [401, 403])
    func authenticationErrors(_ status: Int) async {
        let t = install([.http(status, "nope")])
        await #expect(throws: OutsideModelError.authentication) { _ = try await self.verdict(self.session()) }
        #expect(t.count == 1)
    }

    @Test func badRequestMentioningContextIsContextSizeExceeded() async {
        let body = #"{"error":{"message":"This model's maximum context length is 8192 tokens."}}"#
        let t = install([.http(400, body)])
        await #expect {
            _ = try await self.verdict(self.session())
        } throws: { error in
            if case LanguageModelError.contextSizeExceeded = error { return true }
            return false
        }
        #expect(t.count == 1)
    }

    @Test func otherBadRequestIsHTTPError() async {
        _ = install([.http(400, #"{"error":"bad schema"}"#)])
        await #expect(throws: OutsideModelError.http(400)) { _ = try await self.verdict(self.session()) }
    }

    @Test func transportTimeoutIsTimeout() async {
        _ = install([.error(URLError(.timedOut))])
        await #expect {
            _ = try await self.verdict(self.session())
        } throws: { error in
            if case LanguageModelError.timeout = error { return true }
            return false
        }
    }

    @Test func plainHTTPRefusedExceptLocalhost() async throws {
        let t = install([.http(200, StubTransport.chat(Self.valid))])
        await #expect(throws: OutsideModelError.insecureURL) {
            _ = try await self.verdict(self.session(url: "http://models.example.com/v1"))
        }
        #expect(t.count == 0)
        _ = try await verdict(session(url: "http://localhost:11434/v1"))
        #expect(t.count == 1)
        #expect(t.requests.first?.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
    }
}
