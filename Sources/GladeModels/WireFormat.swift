import Foundation
import FoundationModels

/// A minimal JSON value, used for schemas and for validating replies.
public indirect enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { o[key] } else { nil }
    }

    public var stringValue: String? { if case .string(let s) = self { s } else { nil } }

    public static func parse(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// Removes keys that strict JSON Schema servers reject (such as "x-order").
    func strippingExtensions() -> JSONValue {
        switch self {
        case .object(let o):
            var out: [String: JSONValue] = [:]
            for (k, v) in o where !k.hasPrefix("x-") { out[k] = v.strippingExtensions() }
            return .object(out)
        case .array(let a): return .array(a.map { $0.strippingExtensions() })
        default: return self
        }
    }
}

/// Request and response types for the OpenAI-compatible chat completions format.
enum WireFormat {
    struct Message: Codable, Equatable {
        var role: String
        var content: String
    }

    struct JSONSchemaSpec: Encodable {
        var name: String
        var schema: JSONValue
        var strict: Bool
    }

    struct ResponseFormat: Encodable {
        var type: String
        var json_schema: JSONSchemaSpec?  // swiftlint:disable:this identifier_name
    }

    struct ChatRequest: Encodable {
        var model: String
        var messages: [Message]
        var response_format: ResponseFormat?  // swiftlint:disable:this identifier_name
        var temperature: Double?
        var stream: Bool = false
    }

    struct ChatResponse: Decodable {
        struct Choice: Decodable {
            var message: Message
        }
        struct Usage: Decodable {
            var prompt_tokens: Int?  // swiftlint:disable:this identifier_name
            var completion_tokens: Int?  // swiftlint:disable:this identifier_name
        }
        var choices: [Choice]
        var usage: Usage?
    }

    /// Converts a GenerationSchema to a JSON Schema value.
    static func jsonSchema(_ schema: GenerationSchema) throws -> JSONValue {
        let data = try JSONEncoder().encode(schema)
        return try JSONDecoder().decode(JSONValue.self, from: data).strippingExtensions()
    }

    /// OpenAI-style `strict: true` requires every property to be listed in
    /// `required`; optional properties must instead allow `null`.
    static func strictCompatible(_ v: JSONValue) -> JSONValue {
        switch v {
        case .object(var o):
            for (k, child) in o { o[k] = strictCompatible(child) }
            if case .object(var props)? = o["properties"] {
                var required: [String] = []
                if case .array(let r)? = o["required"] { required = r.compactMap(\.stringValue) }
                for (name, ps) in props where !required.contains(name) {
                    props[name] = .object(["anyOf": .array([ps, .object(["type": .string("null")])])])
                }
                o["properties"] = .object(props)
                o["required"] = .array(props.keys.sorted().map { .string($0) })
            }
            return .object(o)
        case .array(let a): return .array(a.map(strictCompatible))
        default: return v
        }
    }

    /// Maps a session transcript to chat messages.
    static func messages(from transcript: Transcript) -> [Message] {
        func text(_ segments: [Transcript.Segment]) -> String {
            segments.compactMap { seg -> String? in
                switch seg {
                case .text(let t): t.content
                case .structure(let s): s.content.jsonString
                default: nil
                }
            }.joined(separator: "\n")
        }
        var out: [Message] = []
        for entry in transcript {
            switch entry {
            case .instructions(let i): out.append(.init(role: "system", content: text(i.segments)))
            case .prompt(let p): out.append(.init(role: "user", content: text(p.segments)))
            case .response(let r): out.append(.init(role: "assistant", content: text(r.segments)))
            default: continue
            }
        }
        return out
    }
}
