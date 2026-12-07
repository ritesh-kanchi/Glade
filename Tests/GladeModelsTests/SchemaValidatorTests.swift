import Foundation
import FoundationModels
@testable import GladeModels
import Testing

@Suite("SchemaValidator")
struct SchemaValidatorTests {
    static func schema(_ s: GenerationSchema) throws -> JSONValue { try WireFormat.jsonSchema(s) }

    func valid(_ text: String, _ schema: JSONValue) -> Bool {
        (try? SchemaValidator.validate(text, against: schema)) != nil
    }

    @Test func verdictAcceptsValidReplies() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(valid(#"{"verdict":"stillFits","reason":"fits"}"#, s))
        #expect(valid(#"{"verdict":"noLongerFits","suggestedCodeKey":"c3","reason":"policy"}"#, s))
    }

    @Test func verdictRejectsUnknownEnumValue() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(!valid(#"{"verdict":"maybe","reason":"x"}"#, s))
    }

    @Test func verdictRejectsMissingRequiredField() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(!valid(#"{"verdict":"stillFits"}"#, s))
        #expect(!valid(#"{"reason":"x"}"#, s))
    }

    @Test func verdictRejectsAdditionalProperties() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(s["additionalProperties"] == .bool(false))
        #expect(!valid(#"{"verdict":"stillFits","reason":"x","confidence":0.9}"#, s))
    }

    @Test func verdictRejectsWrongTypesAndNonJSON() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(!valid(#"{"verdict":"stillFits","reason":5}"#, s))
        #expect(!valid(#"[]"#, s))
        #expect(!valid("Sure! Here is the JSON", s))
    }

    @Test func suggestionsSchemaUsesRefAndIsResolved() throws {
        let s = try Self.schema(CodeSuggestions.generationSchema)
        let items = try #require(s["properties"]?["items"])
        #expect(items["items"]?["$ref"] != nil)
        #expect(valid(#"{"items":[{"codeKey":"c1","reason":"r"}]}"#, s))
        // The $ref target is enforced: missing field and extra field inside an item.
        #expect(!valid(#"{"items":[{"codeKey":"c1"}]}"#, s))
        #expect(!valid(#"{"items":[{"codeKey":"c1","reason":"r","extra":1}]}"#, s))
        #expect(!valid(#"{"items":[{"codeKey":3,"reason":"r"}]}"#, s))
    }

    @Test func suggestionsSchemaEnforcesMaxItems() throws {
        let s = try Self.schema(CodeSuggestions.generationSchema)
        let three = #"{"items":[{"codeKey":"c1","reason":"r"},{"codeKey":"c2","reason":"r"},{"codeKey":"c3","reason":"r"}]}"#
        let four = #"{"items":[{"codeKey":"c1","reason":"r"},{"codeKey":"c2","reason":"r"},{"codeKey":"c3","reason":"r"},{"codeKey":"c4","reason":"r"}]}"#
        #expect(valid(three, s))
        #expect(!valid(four, s))
        #expect(valid(#"{"items":[]}"#, s))
    }

    @Test func identifierSpansCategoryEnum() throws {
        let s = try Self.schema(IdentifierSpans.generationSchema)
        #expect(valid(#"{"spans":[{"text":"Dana","category":"person"}]}"#, s))
        #expect(!valid(#"{"spans":[{"text":"Dana","category":"pet"}]}"#, s))
    }

    @Test func handWrittenSchemaRules() throws {
        let s = try JSONValue.parse(
            ##"""
            {"type":"object","required":["a","n"],"additionalProperties":false,
             "properties":{"a":{"type":"string","maxLength":3},
                           "n":{"type":"integer"},
                           "opt":{"type":["string","null"]},
                           "list":{"type":"array","minItems":1,"items":{"$ref":"#/$defs/X"}}},
             "$defs":{"X":{"enum":["x","y"]}}}
            """##)
        #expect(valid(#"{"a":"abc","n":2}"#, s))
        #expect(!valid(#"{"a":"abcd","n":2}"#, s))
        #expect(!valid(#"{"a":"a","n":2.5}"#, s))
        #expect(valid(#"{"a":"a","n":2,"opt":null}"#, s))
        #expect(valid(#"{"a":"a","n":2,"list":["x","y"]}"#, s))
        #expect(!valid(#"{"a":"a","n":2,"list":[]}"#, s))
        #expect(!valid(#"{"a":"a","n":2,"list":["z"]}"#, s))
        let bad = try JSONValue.parse(##"{"$ref":"#/$defs/Missing"}"##)
        #expect(!valid(#"{}"#, bad))
    }

    @Test func failureNamesThePath() throws {
        let s = try Self.schema(RedefinitionVerdict.generationSchema)
        #expect(throws: SchemaValidator.Failure(path: "$.verdict", message: "value not in enum")) {
            try SchemaValidator.validate(#"{"verdict":"maybe","reason":"x"}"#, against: s)
        }
    }
}
