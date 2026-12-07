import Foundation
import GladeStore

/// One anonymized speaker turn, ready to publish.
public struct AnonymizedTurn: Sendable, Equatable {
    public var index: Int
    public var role: SpeakerRole
    public var speakerLabel: String
    public var text: String
    public var startTime: Double
    public var endTime: Double
}

/// One placeholder-list entry (stored only in the local store).
public struct PlaceholderValue: Sendable, Equatable, Hashable {
    public var placeholder: String
    public var category: PlaceholderCategory
    public var originalText: String
}

public struct AnonymizationResult: Sendable, Equatable {
    public var turns: [AnonymizedTurn]
    public var entries: [PlaceholderValue]
}

/// Replaces flagged spans with placeholders numbered per category per transcript
/// in order of first appearance (`[PERSON_1]`, `[PLACE_2]`). The same original
/// text always gets the same placeholder. Original speaker labels are added to
/// the placeholder list as `person` entries and replaced with generated labels
/// ("Interviewer", "Participant 1", ...).
public enum PlaceholderAssigner {
    static func key(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func assign(
        raw: [RawTurn], flags: [Flag], roles: [String: SpeakerRole]
    ) -> AnonymizationResult {
        var counters: [PlaceholderCategory: Int] = [:]
        var byKey: [String: String] = [:]
        var entries: [PlaceholderValue] = []

        func placeholder(for original: String, canonical: String?, category: PlaceholderCategory) -> String {
            let k = key(canonical ?? original)
            let p: String
            if let existing = byKey[k] {
                p = existing
            } else {
                counters[category, default: 0] += 1
                p = "[\(category.rawValue.uppercased())_\(counters[category]!)]"
                byKey[k] = p
                if let canonical, key(canonical) != key(original) {
                    entries.append(.init(placeholder: p, category: category, originalText: canonical))
                }
            }
            let v = PlaceholderValue(placeholder: p, category: category, originalText: original)
            if !entries.contains(where: { key($0.originalText) == key(original) }) { entries.append(v) }
            return p
        }

        // Generated speaker labels, numbered by first appearance.
        var generated: [String: String] = [:]
        var participantCount = 0
        var interviewerCount = 0
        for t in raw where generated[t.speakerLabel] == nil {
            let role = roles[t.speakerLabel] ?? defaultRole(for: t.speakerLabel)
            if role == .interviewer {
                interviewerCount += 1
                generated[t.speakerLabel] = interviewerCount == 1 ? "Interviewer" : "Interviewer \(interviewerCount)"
            } else {
                participantCount += 1
                generated[t.speakerLabel] = "Participant \(participantCount)"
            }
        }

        var turns: [AnonymizedTurn] = []
        for (i, t) in raw.enumerated() {
            let ns = t.text as NSString
            var out = ""
            var cursor = 0
            for f in flags.filter({ $0.turnIndex == i }).sorted(by: { $0.range.location < $1.range.location }) {
                let r = NSIntersectionRange(f.range, NSRange(location: 0, length: ns.length))
                guard r.length > 0, r.location >= cursor else { continue }
                out += ns.substring(with: NSRange(location: cursor, length: r.location - cursor))
                out += placeholder(for: ns.substring(with: r), canonical: f.canonical, category: f.category)
                cursor = r.end
            }
            out += ns.substring(from: cursor)
            let role = roles[t.speakerLabel] ?? defaultRole(for: t.speakerLabel)
            turns.append(
                AnonymizedTurn(
                    index: i, role: role, speakerLabel: generated[t.speakerLabel] ?? "Participant",
                    text: out, startTime: t.startTime ?? 0, endTime: t.endTime ?? 0))
        }

        // Original speaker labels that are names go on the list as person entries.
        for label in raw.map(\.speakerLabel) where !SpeakerNameDetector.isGeneric(label) {
            if !entries.contains(where: { key($0.originalText) == key(label) }) {
                _ = placeholder(for: label, canonical: nil, category: .person)
            }
        }
        return AnonymizationResult(turns: turns, entries: entries)
    }

    public static func defaultRole(for label: String) -> SpeakerRole {
        let l = label.lowercased()
        if l.hasPrefix("interviewer") || ["i", "q", "int", "moderator", "facilitator"].contains(l) {
            return .interviewer
        }
        return .interviewee
    }
}

/// The publish-time check: every placeholder's original text, searched
/// case-insensitively (as whole words where it begins and ends with a letter or
/// digit) in the anonymized text, generated labels, and title.
public enum PublishCheck {
    public struct Leak: Sendable, Equatable, Hashable {
        public var originalText: String
        /// The category of the placeholder entry this text came from, so the
        /// review screen can re-flag it under the same category.
        public var category: PlaceholderCategory
        /// Turn index, or nil for the title or a speaker label.
        public var turnIndex: Int?
        public var range: NSRange?
    }

    /// Each distinct leaked text once, sorted, with its category: the rows the
    /// review screen offers to flag.
    public static func leakedTexts(_ leaks: [Leak]) -> [(text: String, category: PlaceholderCategory)] {
        var seen: [String: PlaceholderCategory] = [:]
        for l in leaks where seen[l.originalText] == nil { seen[l.originalText] = l.category }
        return seen.keys.sorted().map { ($0, seen[$0]!) }
    }

    public static func findLeaks(in result: AnonymizationResult, title: String) -> [Leak] {
        var leaks: [Leak] = []
        for e in result.entries {
            let needle = e.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard needle.count >= 2 else { continue }
            let escaped = NSRegularExpression.escapedPattern(for: needle)
            let lead = needle.first.map { $0.isLetter || $0.isNumber } == true ? #"\b"# : ""
            let trail = needle.last.map { $0.isLetter || $0.isNumber } == true ? #"\b"# : ""
            guard let re = try? NSRegularExpression(pattern: lead + escaped + trail, options: [.caseInsensitive])
            else { continue }
            func scan(_ s: String, _ turn: Int?) {
                for m in re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
                    leaks.append(Leak(originalText: needle, category: e.category, turnIndex: turn, range: m.range))
                }
            }
            for t in result.turns {
                scan(t.text, t.index)
                scan(t.speakerLabel, nil)
            }
            scan(title, nil)
        }
        return Array(Set(leaks)).sorted { ($0.turnIndex ?? -1, $0.range?.location ?? 0) < ($1.turnIndex ?? -1, $1.range?.location ?? 0) }
    }
}
