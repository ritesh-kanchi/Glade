import Foundation
import FoundationModels
import GladeModels
import GladeStore
import NaturalLanguage

public enum DetectorKind: String, Sendable, Hashable, CaseIterable, Codable {
    case nameTagger, pattern, model, speakerName, manual
}

/// One detector hit in one turn (UTF-16 range).
public struct DetectionSpan: Sendable, Hashable {
    public var range: NSRange
    public var category: PlaceholderCategory
    public var source: DetectorKind
    /// Text whose placeholder this span should share (for example, a first
    /// name shares the full speaker name's placeholder).
    public var canonical: String?

    public init(range: NSRange, category: PlaceholderCategory, source: DetectorKind, canonical: String? = nil) {
        self.range = range
        self.category = category
        self.source = source
        self.canonical = canonical
    }
}

/// Apple's NaturalLanguage name tagger: people, places, organizations.
public enum NameTaggerDetector {
    public static func detect(_ text: String) -> [DetectionSpan] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [DetectionSpan] = []
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
            options: [.omitPunctuation, .omitWhitespace, .joinNames]
        ) { tag, range in
            let category: PlaceholderCategory? =
                switch tag {
                case .personalName?: .person
                case .placeName?: .place
                case .organizationName?: .organization
                default: nil
                }
            if let category {
                out.append(.init(range: NSRange(range, in: text), category: category, source: .nameTagger))
            }
            return true
        }
        return out
    }
}

/// Identifiers with fixed shapes: email addresses, phone numbers, URLs, dates,
/// ages ("I'm 34", "34 years old"), and runs of 6 or more digits.
public enum PatternDetector {
    static let months =
        "(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"

    static let patterns: [(String, PlaceholderCategory)] = [
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, .person),
        (#"(?:https?://|www\.)[^\s]+"#, .other),
        (#"(?:\+?1[\s.-]?)?(?:\(\d{3}\)|\d{3})[\s.-]?\d{3}[\s.-]\d{4}"#, .other),
        (#"\b\d{1,2}/\d{1,2}/\d{2,4}\b"#, .other),
        (#"\b\d{4}-\d{2}-\d{2}\b"#, .other),
        (#"\b"# + months + #"\.?\s+\d{1,2}(?:st|nd|rd|th)?(?:,\s*\d{4})?\b"#, .other),
        (#"\b\d{1,2}(?:st|nd|rd|th)?\s+(?:of\s+)?"# + months + #"(?:,?\s*\d{4})?\b"#, .other),
        (#"\b(?:I'm|I am|aged?|age of)\s+\d{1,3}\b"#, .other),
        (#"\b\d{1,3}[\s-]years?[\s-]old\b"#, .other),
        (#"\b\d{6,}\b"#, .other),
    ]

    static let compiled: [(NSRegularExpression, PlaceholderCategory)] = patterns.compactMap {
        guard let re = try? NSRegularExpression(pattern: $0.0, options: [.caseInsensitive]) else { return nil }
        return (re, $0.1)
    }

    public static func detect(_ text: String) -> [DetectionSpan] {
        let ns = text as NSString
        var out: [DetectionSpan] = []
        for (re, cat) in compiled {
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                out.append(.init(range: m.range, category: cat, source: .pattern))
            }
        }
        return out
    }
}

/// Occurrences of the original speaker labels (and their name parts) in text.
public enum SpeakerNameDetector {
    /// Labels that are roles, not names; never treated as identifiers.
    public static func isGeneric(_ label: String) -> Bool {
        let l = label.trimmingCharacters(in: .whitespaces).lowercased()
        let generic: Set<String> = [
            "interviewer", "interviewee", "participant", "respondent", "speaker", "unknown",
            "moderator", "facilitator", "i", "q", "a", "r", "p", "int", "resp",
        ]
        if generic.contains(l) { return true }
        return l.range(
            of: #"^(participant|respondent|speaker|interviewer|interviewee|p|s|r)\s*\d+$"#,
            options: .regularExpression) != nil
    }

    public static func detect(_ text: String, labels: [String]) -> [DetectionSpan] {
        let ns = text as NSString
        var out: [DetectionSpan] = []
        for label in labels where !isGeneric(label) {
            var needles = [label]
            needles += label.split(separator: " ").map(String.init).filter { $0.count >= 3 && $0.first?.isUppercase == true }
            for needle in needles {
                let escaped = NSRegularExpression.escapedPattern(for: needle)
                guard let re = try? NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#, options: [.caseInsensitive])
                else { continue }
                for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    out.append(.init(range: m.range, category: .person, source: .speakerName, canonical: label))
                }
            }
        }
        return out
    }
}

/// One structured on-device call per turn asking for indirect identifiers (job
/// titles, specific places, unique events, named relationships), instructed to
/// flag when unsure. A refusal, error, or unavailable model marks the turn
/// "not checked". Always uses the on-device model: this sees raw text.
public struct IndirectIdentifierDetector: Sendable {
    public enum Result: Sendable, Equatable {
        case spans([DetectionSpan])
        case notChecked
    }

    static let instructions = """
        You help protect the privacy of research interview participants. Read the text \
        and list every span that could help identify a specific person, directly or \
        indirectly: names of people, places, or organizations; job titles that are rare \
        or unique; specific places; unique events; named relationships (for example \
        "my sister, the department chair"). Copy each span exactly as it appears. \
        Include a span when you are unsure. If there are none, return an empty list.
        """

    let model: ModelChoice?

    /// `model` defaults to the on-device model when available.
    public init(model: ModelChoice? = SystemLanguageModel.default.isAvailable ? ModelProvider.onDevice : nil) {
        if let model { precondition(!(model.model is OpenAICompatibleModel), "Identifier detection is on-device only") }
        self.model = model
    }

    public func detect(_ text: String) async -> Result {
        guard let model else { return .notChecked }
        do {
            let r = try await StructuredResponder.respond(
                IdentifierSpans.self, prompt: "TEXT:\n" + text, instructions: Self.instructions, choice: model)
            return .spans(Self.locate(r, in: text))
        } catch {
            return .notChecked
        }
    }

    /// Finds every occurrence of each returned span in the text.
    static func locate(_ spans: IdentifierSpans, in text: String) -> [DetectionSpan] {
        let ns = text as NSString
        var out: [DetectionSpan] = []
        for s in spans.spans {
            let needle = s.text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard needle.count >= 2 else { continue }
            let cat: PlaceholderCategory =
                switch s.category {
                case .person: .person
                case .place: .place
                case .organization: .organization
                case .other: .other
                }
            var search = NSRange(location: 0, length: ns.length)
            while true {
                let m = ns.range(of: needle, options: [.caseInsensitive], range: search)
                if m.location == NSNotFound { break }
                out.append(.init(range: m, category: cat, source: .model))
                let next = m.end
                search = NSRange(location: next, length: ns.length - next)
            }
        }
        return out
    }
}
