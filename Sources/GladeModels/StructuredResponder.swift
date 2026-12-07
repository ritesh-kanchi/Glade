import Foundation
import FoundationModels

/// Asks a model for a structured (`Generable`) reply.
///
/// Check S2 found that the on-device model's guardrails reject *guided*
/// generation for benign prompts whose codebook text mentions AI (for example
/// "Statements about how far participants rely on AI tools"), while plain-text
/// generation with `permissiveContentTransformations` accepts the same prompt.
/// So when the on-device model rejects a guided request on guardrails, this
/// retries once as text generation with the JSON Schema in the prompt and
/// validates the reply with `SchemaValidator`. A reply that still fails
/// surfaces as an invalid output; a second guardrail rejection surfaces as-is.
public enum StructuredResponder {
    public static func respond<T: Generable>(
        _ type: T.Type, prompt: String, instructions: String, choice: ModelChoice
    ) async throws -> T {
        let session = choice.makeSession(instructions: instructions)
        do {
            return try await session.respond(to: prompt, generating: T.self).content
        } catch let error as LanguageModelError {
            guard choice.isOnDevice, choice.model is SystemLanguageModel,
                ModelErrors.classify(error) == .declined
            else { throw error }
        }
        return try await textFallback(type, prompt: prompt, instructions: instructions, choice: choice)
    }

    static func textFallback<T: Generable>(
        _ type: T.Type, prompt: String, instructions: String, choice: ModelChoice
    ) async throws -> T {
        let schema = try WireFormat.jsonSchema(T.generationSchema)
        let shape = SchemaValidator.describe(schema, root: schema)
        let session = choice.makeSession(instructions: instructions)
        let full = prompt + "\n\nReply with only one JSON object and no other text, in this shape:\n" + shape
        let text = try await session.respond(to: full).content
        do {
            let parsed = try JSONValue.parse(extractJSON(text))
            let pruned = SchemaValidator.prune(parsed, schema, root: schema)
            let json = String(decoding: try JSONEncoder().encode(pruned), as: UTF8.self)
            try SchemaValidator.validate(json, against: schema)
            return try T(try GeneratedContent(json: json))
        } catch {
            throw OutsideModelError.invalidReply("text fallback: \(error)")
        }
    }

    /// The first top-level JSON object in `text` (models sometimes add prose or code fences).
    static func extractJSON(_ text: String) -> String {
        let t = OpenAICompatibleExecutor.stripCodeFence(text)
        guard let start = t.firstIndex(of: "{") else { return t }
        var depth = 0
        var inString = false
        var escaped = false
        for i in t[start...].indices {
            let c = t[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            if c == "\"" { inString = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 { return String(t[start...i]) }
            }
        }
        return t
    }
}
