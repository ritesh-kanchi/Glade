import Foundation
import FoundationModels
import GladeShared
import GladeStore

public enum OutsideModelError: Error, Equatable, LocalizedError {
    /// The project policy does not allow this request's content to leave the device.
    case policyRefused(policy: ModelPolicy, label: SharedText.Label)
    case insecureURL
    case authentication
    case invalidReply(String)
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .policyRefused: "The project's model policy does not allow sending this to an outside model."
        case .insecureURL: "Outside models must use HTTPS (plain HTTP is allowed only for localhost)."
        case .authentication: "The outside model rejected the API key."
        case .invalidReply(let why): "The outside model's reply did not match the expected format (\(why))."
        case .http(let code): "The outside model returned HTTP \(code)."
        }
    }
}

/// Sends one HTTP request. The default uses URLSession; tests install a stub.
public protocol OutsideTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: OutsideTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// Process-wide hooks for tests: transport, retry sleep, and API key lookup.
public final class OutsideModelEnvironment: Sendable {
    public static let shared = OutsideModelEnvironment()
    private let lock = NSLock()
    nonisolated(unsafe) private var _transport: any OutsideTransport = URLSessionTransport()
    nonisolated(unsafe) private var _sleep: @Sendable (Double) async throws -> Void = { s in
        try await Task.sleep(for: .seconds(s))
    }
    nonisolated(unsafe) private var _apiKey: (@Sendable (URL, String) -> String?)?

    public var transport: any OutsideTransport {
        get { lock.withLock { _transport } }
        set { lock.withLock { _transport = newValue } }
    }
    public var sleep: @Sendable (Double) async throws -> Void {
        get { lock.withLock { _sleep } }
        set { lock.withLock { _sleep = newValue } }
    }
    public var apiKeyOverride: (@Sendable (URL, String) -> String?)? {
        get { lock.withLock { _apiKey } }
        set { lock.withLock { _apiKey = newValue } }
    }

    public func reset() {
        transport = URLSessionTransport()
        sleep = { s in try await Task.sleep(for: .seconds(s)) }
        apiKeyOverride = nil
    }
}

/// The only code in Glade that opens a network connection to a model (G5).
/// Before each request it re-reads the project policy and refuses unless the
/// policy allows the request's label.
public struct OpenAICompatibleExecutor: LanguageModelExecutor {
    public typealias Model = OpenAICompatibleModel
    public typealias Configuration = OpenAICompatibleModel.Configuration

    let configuration: Configuration
    static let requestTimeout: TimeInterval = 60

    public init(configuration: Configuration) throws {
        self.configuration = configuration
    }

    public func respond(
        to request: LanguageModelExecutorGenerationRequest, model: OpenAICompatibleModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        let cfg = configuration
        // 1. Policy check, re-read right before sending.
        let policy = PolicyRegistry.shared.policy(for: cfg.projectID)
        guard OutsidePolicy.allows(policy: policy, label: cfg.label) else {
            throw OutsideModelError.policyRefused(policy: policy, label: cfg.label)
        }
        // 2. Transport security.
        guard Self.isAllowedURL(cfg.baseURL) else { throw OutsideModelError.insecureURL }

        // 3. Map the request.
        let schema = try request.schema.map { try WireFormat.jsonSchema($0) }
        var body = WireFormat.ChatRequest(
            model: cfg.modelName, messages: WireFormat.messages(from: request.transcript),
            response_format: nil, temperature: request.generationOptions.temperature)
        // Strict servers need every property required, with optionals nullable.
        let sentSchema = schema.map(WireFormat.strictCompatible)
        if let schema, let sentSchema {
            body.response_format = .init(
                type: "json_schema",
                json_schema: .init(name: Self.schemaName(schema), schema: sentSchema, strict: true))
        }

        // 4. Send; validate against the schema; one retry on an invalid reply.
        var lastFailure = ""
        for _ in 0..<2 {
            let (content, usage) = try await send(body, cfg: cfg)
            var reply = Self.stripCodeFence(content)
            if let sentSchema {
                do {
                    // Validate against the schema that was sent, then drop nulls
                    // (absent optionals) before the session decodes the reply.
                    try SchemaValidator.validate(reply, against: sentSchema)
                    reply = try Self.removingNulls(reply)
                } catch {
                    lastFailure = String(describing: error)
                    continue
                }
            }
            await channel.send(.response(action: .appendText(reply, tokenCount: usage.output)))
            await channel.send(
                .response(
                    action: .updateUsage(
                        input: .init(totalTokenCount: usage.input, cachedTokenCount: 0),
                        output: .init(totalTokenCount: usage.output, reasoningTokenCount: 0))))
            return
        }
        throw OutsideModelError.invalidReply(lastFailure)
    }

    static func isAllowedURL(_ url: URL) -> Bool {
        if url.scheme == "https" { return true }
        guard url.scheme == "http", let host = url.host() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    static func schemaName(_ schema: JSONValue) -> String {
        let raw = schema["title"]?.stringValue ?? "response"
        let cleaned = raw.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        return cleaned.isEmpty ? "response" : cleaned
    }

    /// Re-encodes JSON without null-valued object members.
    static func removingNulls(_ json: String) throws -> String {
        func strip(_ v: JSONValue) -> JSONValue {
            switch v {
            case .object(let o): .object(o.filter { $0.value != .null }.mapValues(strip))
            case .array(let a): .array(a.map(strip))
            default: v
            }
        }
        let data = try JSONEncoder().encode(strip(try JSONValue.parse(json)))
        return String(decoding: data, as: UTF8.self)
    }

    static func stripCodeFence(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let nl = t.firstIndex(of: "\n") { t = String(t[t.index(after: nl)...]) }
            if t.hasSuffix("```") { t = String(t.dropLast(3)) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sends one chat request with transport retry rules: one retry on 429 or
    /// 5xx after Retry-After or 2 seconds.
    private func send(_ body: WireFormat.ChatRequest, cfg: Configuration) async throws -> (
        String, (input: Int, output: Int)
    ) {
        let env = OutsideModelEnvironment.shared
        var urlRequest = URLRequest(url: cfg.baseURL.appending(path: "chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = cfg.timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = env.apiKeyOverride?(cfg.baseURL, cfg.keychainService)
            ?? KeychainCredentialStore(service: cfg.keychainService).read(for: cfg.baseURL)
        if let key, !key.isEmpty { urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        urlRequest.httpBody = try JSONEncoder().encode(body)

        for attempt in 0..<2 {
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await env.transport.send(urlRequest)
            } catch let error as URLError where error.code == .timedOut {
                throw LanguageModelError.timeout(.init(debugDescription: "Outside model timed out"))
            }

            switch response.statusCode {
            case 200..<300:
                let decoded: WireFormat.ChatResponse
                do { decoded = try JSONDecoder().decode(WireFormat.ChatResponse.self, from: data) } catch {
                    throw OutsideModelError.invalidReply("undecodable response")
                }
                guard let content = decoded.choices.first?.message.content else {
                    throw OutsideModelError.invalidReply("no choices")
                }
                return (
                    content,
                    (decoded.usage?.prompt_tokens ?? 0, decoded.usage?.completion_tokens ?? 0)
                )
            case 401, 403:
                throw OutsideModelError.authentication
            case 429, 500..<600:
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
                if attempt == 0 {
                    try await env.sleep(retryAfter)
                    continue
                }
                if response.statusCode == 429 {
                    throw LanguageModelError.rateLimited(
                        .init(resetDate: Date().addingTimeInterval(retryAfter), debugDescription: "HTTP 429"))
                }
                throw OutsideModelError.http(response.statusCode)
            case 400:
                let text = String(data: data, encoding: .utf8)?.lowercased() ?? ""
                if text.contains("context") {
                    throw LanguageModelError.contextSizeExceeded(
                        .init(contextSize: 0, tokenCount: 0, debugDescription: "Outside model context exceeded"))
                }
                throw OutsideModelError.http(400)
            default:
                throw OutsideModelError.http(response.statusCode)
            }
        }
        throw OutsideModelError.http(503)
    }
}
