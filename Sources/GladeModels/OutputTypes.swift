import FoundationModels

// Structured output types shared by the on-device model, outside models, and
// the mock. Shortlisted codes are referred to by short keys ("c1"..."c12")
// shown in the prompt; GladeAssistant maps keys back to code IDs and rejects
// any key outside the shortlist.

@Generable
public struct RedefinitionVerdict: Sendable, Equatable {
    @Generable
    public enum Fit: String, Sendable, Equatable {
        case stillFits, noLongerFits
    }

    @Guide(description: "stillFits if the excerpt still matches the NEW definition; noLongerFits otherwise. Use stillFits when unsure.")
    public var verdict: Fit

    @Guide(description: "Key of a better-fitting shortlisted code (for example c3), only when verdict is noLongerFits. Omit otherwise.")
    public var suggestedCodeKey: String?

    @Guide(description: "One short sentence explaining the verdict, at most 200 characters, quoting at most 10 words of the excerpt.")
    public var reason: String

    public init(verdict: Fit, suggestedCodeKey: String? = nil, reason: String) {
        self.verdict = verdict
        self.suggestedCodeKey = suggestedCodeKey
        self.reason = reason
    }
}

@Generable
public struct CodeSuggestions: Sendable, Equatable {
    @Generable
    public struct Item: Sendable, Equatable {
        @Guide(description: "Key of a shortlisted code, for example c3.")
        public var codeKey: String
        @Guide(description: "One short reason, at most 120 characters.")
        public var reason: String

        public init(codeKey: String, reason: String) {
            self.codeKey = codeKey
            self.reason = reason
        }
    }

    @Guide(description: "Up to three codes from the shortlist that fit the passage, best first.", .maximumCount(3))
    public var items: [Item]

    public init(items: [Item]) { self.items = items }
}

@Generable
public struct IdentifierSpans: Sendable, Equatable {
    @Generable
    public enum Category: String, Sendable, Equatable {
        case person, place, organization, other
    }

    @Generable
    public struct Span: Sendable, Equatable {
        @Guide(description: "The exact words from the text that could identify someone, copied verbatim.")
        public var text: String
        public var category: Category

        public init(text: String, category: Category) {
            self.text = text
            self.category = category
        }
    }

    @Guide(description: "Every possibly identifying span. Include a span when unsure.")
    public var spans: [Span]

    public init(spans: [Span]) { self.spans = spans }
}
