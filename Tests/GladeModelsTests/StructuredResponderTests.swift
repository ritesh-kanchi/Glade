import Foundation
import FoundationModels
import GladeTestSupport
import Testing

@testable import GladeModels

/// The on-device text fallback (check S2): extract, prune, validate, decode.
@Suite struct StructuredResponderTests {
    @Test func extractsFirstObjectFromProseAndFences() {
        #expect(StructuredResponder.extractJSON("Sure! {\"a\": 1} trailing") == "{\"a\": 1}")
        #expect(StructuredResponder.extractJSON("```json\n{\"a\": {\"b\": \"}\"}}\n```") == "{\"a\": {\"b\": \"}\"}}")
        #expect(StructuredResponder.extractJSON("no json here") == "no json here")
        #expect(StructuredResponder.extractJSON("{\"s\": \"quote \\\" inside\"}") == "{\"s\": \"quote \\\" inside\"}")
    }

    func schema<T: Generable>(_ t: T.Type) throws -> JSONValue {
        try WireFormat.jsonSchema(T.generationSchema)
    }

    @Test func pruneDropsUndeclaredKeysRecursively() throws {
        let s = try schema(CodeSuggestions.self)
        let v = try JSONValue.parse(
            #"{"title":"x","type":"object","items":[{"codeKey":"c1","reason":"r","extra":true}]}"#)
        let pruned = SchemaValidator.prune(v, s, root: s)
        #expect(pruned["title"] == nil)
        #expect(pruned["type"] == nil)
        guard case .array(let items)? = pruned["items"], case .object(let first)? = items.first else {
            Issue.record("items missing")
            return
        }
        #expect(Set(first.keys) == ["codeKey", "reason"])
        let json = String(decoding: try JSONEncoder().encode(pruned), as: UTF8.self)
        try SchemaValidator.validate(json, against: s)
    }

    @Test func describeListsFieldsAndEnums() throws {
        let s = try schema(RedefinitionVerdict.self)
        let d = SchemaValidator.describe(s, root: s)
        #expect(d.contains("\"verdict\""))
        #expect(d.contains("\"stillFits\""))
        #expect(d.contains("\"noLongerFits\""))
        #expect(d.contains("\"reason\": string"))
    }

    @Test func strictSchemaRequiresEveryPropertyAndMakesOptionalsNullable() throws {
        let s = WireFormat.strictCompatible(try schema(RedefinitionVerdict.self))
        guard case .array(let req)? = s["required"], case .object(let props)? = s["properties"] else {
            Issue.record("schema shape")
            return
        }
        #expect(Set(req.compactMap(\.stringValue)) == Set(props.keys))
        // The optional key may now be null, and a reply with null validates.
        try SchemaValidator.validate(#"{"verdict":"stillFits","suggestedCodeKey":null,"reason":"ok"}"#, against: s)
    }

    @MainActor
    @Test func textFallbackPrunesEchoedSchemaKeysAndDecodes() async throws {
        let script = MockScript { _ in
            .text(#"Here you go: {"title":"RedefinitionVerdict","verdict":"noLongerFits","suggestedCodeKey":"c2","reason":"Policy limit."}"#)
        }
        let choice = ModelChoice(model: MockLanguageModel(script: script), name: "mock", isOnDevice: true)
        let v = try await StructuredResponder.textFallback(
            RedefinitionVerdict.self, prompt: "PROMPT", instructions: "INSTR", choice: choice)
        #expect(v.verdict == .noLongerFits)
        #expect(v.suggestedCodeKey == "c2")
        // The fallback asks for JSON in a described shape, not a raw schema.
        let prompt = script.requests.first?.prompt ?? ""
        #expect(prompt.hasPrefix("PROMPT"))
        #expect(prompt.contains("\"verdict\""))
        #expect(script.requests.first?.schemaName == nil)
    }

    @MainActor
    @Test func textFallbackRejectsInvalidReplies() async throws {
        let choice = ModelChoice(
            model: MockLanguageModel(script: MockScript { _ in .text(#"{"verdict":"maybe","reason":"?"}"#) }),
            name: "mock", isOnDevice: true)
        await #expect(throws: OutsideModelError.self) {
            _ = try await StructuredResponder.textFallback(
                RedefinitionVerdict.self, prompt: "p", instructions: "i", choice: choice)
        }
        #expect(ModelErrors.classify(OutsideModelError.invalidReply("x")) == .invalidOutput)
    }

    @MainActor
    @Test func respondUsesGuidedGenerationAndOnlyFallsBackForTheSystemModel() async throws {
        // A mock (not SystemLanguageModel) that declines: the guardrail error surfaces as-is.
        let declining = ModelChoice(
            model: MockLanguageModel(script: MockScript { _ in .guardrailViolation }), name: "mock", isOnDevice: true)
        await #expect(throws: LanguageModelError.self) {
            _ = try await StructuredResponder.respond(
                RedefinitionVerdict.self, prompt: "p", instructions: "i", choice: declining)
        }
        let ok = ModelChoice(
            model: MockLanguageModel(script: MockScript { _ in
                .value(RedefinitionVerdict(verdict: .stillFits, reason: "fine"))
            }), name: "mock", isOnDevice: true)
        let v = try await StructuredResponder.respond(RedefinitionVerdict.self, prompt: "p", instructions: "i", choice: ok)
        #expect(v.verdict == .stillFits)
    }
}
