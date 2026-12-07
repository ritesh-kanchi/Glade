import Foundation
import GladeStore

/// Text that may be included in a model request. It can be created only from
/// synced (anonymized) entities. There is no creator that takes a `String`, a
/// `Note`, or any local entity, so raw text can reach a model only after
/// `Publisher` has written it into a `SpeakerTurn` (G5).
public struct SharedText: Sendable, Hashable {
    public enum Label: Int, Sendable, Comparable, Hashable, Codable {
        case codebook = 0
        case transcript = 1

        public static func < (a: Label, b: Label) -> Bool { a.rawValue < b.rawValue }
    }

    public let label: Label
    public let text: String

    // Internal: not callable outside GladeShared.
    init(label: Label, text: String) {
        self.label = label
        self.text = text
    }

    /// The full text of a published speaker turn.
    public static func turn(_ turn: SpeakerTurn) -> SharedText {
        SharedText(label: .transcript, text: turn.text)
    }

    /// A code's name and current definition.
    public static func code(_ code: Code) -> SharedText {
        SharedText(label: .codebook, text: "\(code.name): \(code.definition)")
    }

    /// A code's name only.
    public static func codeName(_ code: Code) -> SharedText {
        SharedText(label: .codebook, text: code.name)
    }

    /// A code's current definition only.
    public static func definition(_ code: Code) -> SharedText {
        SharedText(label: .codebook, text: code.definition)
    }

    /// The old or new definition recorded in a synced `CodebookChange`.
    public static func changeDefinition(_ change: CodebookChange, old: Bool) -> SharedText {
        SharedText(label: .codebook, text: old ? change.oldDefinition : change.newDefinition)
    }

    /// The words a coding covers, read from its synced turn.
    public static func excerpt(_ coding: Coding) -> SharedText {
        guard let turn = coding.turn else { return SharedText(label: .transcript, text: coding.quotedText) }
        return selection(in: turn, range: coding.range)
    }

    /// A selected range of a published speaker turn (UTF-16 offsets).
    public static func selection(in turn: SpeakerTurn, range: NSRange) -> SharedText {
        let ns = turn.text as NSString
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        return SharedText(label: .transcript, text: ns.substring(with: clamped))
    }
}

/// A model prompt assembled from fixed framing text (`StaticString`, so it must be
/// a literal in source) and `SharedText` values. Dynamic text can enter a prompt
/// only as `SharedText`.
public struct SharedPrompt: Sendable {
    public enum Part: Sendable {
        case fixed(String)
        case shared(SharedText)
        case identifier(String)
    }

    public private(set) var parts: [Part] = []

    public init() {}

    public mutating func fixed(_ s: StaticString) { parts.append(.fixed(s.description)) }
    public mutating func shared(_ t: SharedText) { parts.append(.shared(t)) }
    /// A short opaque key (such as "c3") used to refer to a shortlisted code. Keys
    /// must match `^[a-z][0-9]{1,3}$`; anything else is dropped.
    public mutating func key(_ k: String) {
        guard k.range(of: #"^[a-z][0-9]{1,3}$"#, options: .regularExpression) != nil else { return }
        parts.append(.identifier(k))
    }
    /// A small integer (such as a character limit) rendered into the prompt.
    public mutating func number(_ n: Int) { parts.append(.identifier(String(n))) }

    /// The highest label among shared parts; nil when no shared text is included.
    public var highestLabel: SharedText.Label? {
        parts.compactMap { if case .shared(let t) = $0 { t.label } else { nil } }.max()
    }

    public var rendered: String {
        parts.map {
            switch $0 {
            case .fixed(let s): s
            case .shared(let t): t.text
            case .identifier(let k): k
            }
        }.joined()
    }
}
