import Foundation
import GladeStore
import Observation

public enum AnonymizationError: Error, LocalizedError, Equatable {
    case unacknowledgedTurns([Int])
    case notReviewing
    case originalTextRemains(Int)

    public var errorDescription: String? {
        switch self {
        case .unacknowledgedTurns(let t):
            "Open and acknowledge every \"not checked\" turn first (\(t.count) remaining)."
        case .notReviewing: "Start the review before confirming."
        case .originalTextRemains(let n):
            "Original identifying text still appears \(n) time\(n == 1 ? "" : "s"). Flag it before confirming."
        }
    }
}

/// Runs every detector over a raw transcript.
public struct Anonymizer: Sendable {
    let indirect: IndirectIdentifierDetector?

    /// Pass `indirect: nil` to skip the model detector; every turn is then "not checked".
    public init(indirect: IndirectIdentifierDetector?) { self.indirect = indirect }

    public struct Output: Sendable {
        public var flags: [Flag]
        public var notChecked: Set<Int>
    }

    public func run(_ raw: [RawTurn], progress: (@Sendable (Int, Int) -> Void)? = nil) async -> Output {
        let labels = Array(Set(raw.map(\.speakerLabel)))
        var flags: [Flag] = []
        var notChecked: Set<Int> = []
        for (i, t) in raw.enumerated() {
            progress?(i, raw.count)
            var spans = NameTaggerDetector.detect(t.text) + PatternDetector.detect(t.text)
                + SpeakerNameDetector.detect(t.text, labels: labels)
            if let indirect {
                switch await indirect.detect(t.text) {
                case .spans(let s): spans += s
                case .notChecked: notChecked.insert(i)
                }
            } else {
                notChecked.insert(i)
            }
            flags += FlagMerger.merge(spans, turnIndex: i)
        }
        progress?(raw.count, raw.count)
        return Output(flags: flags, notChecked: notChecked)
    }
}

/// The upload review (G3). States: unreviewed, reviewing, confirmed. The
/// uploader sees flagged spans, "not checked" turns, and the full anonymized
/// text; can add, remove, or edit flags; and must acknowledge every "not
/// checked" turn before Confirm is enabled.
@MainActor
@Observable
public final class AnonymizationSession {
    public enum State: Equatable, Sendable { case unreviewed, reviewing, confirmed }

    public var title: String
    public let raw: [RawTurn]
    public private(set) var flags: [Flag]
    public private(set) var notChecked: Set<Int>
    public private(set) var acknowledged: Set<Int> = []
    public private(set) var state: State = .unreviewed
    /// Role per original speaker label, set by the uploader.
    public var roles: [String: SpeakerRole]

    public init(title: String, raw: [RawTurn], detection: Anonymizer.Output) {
        self.title = title
        self.raw = raw
        self.flags = detection.flags
        self.notChecked = detection.notChecked
        var roles: [String: SpeakerRole] = [:]
        for t in raw where roles[t.speakerLabel] == nil {
            roles[t.speakerLabel] = PlaceholderAssigner.defaultRole(for: t.speakerLabel)
        }
        self.roles = roles
    }

    public var speakerLabels: [String] {
        var seen: [String] = []
        for t in raw where !seen.contains(t.speakerLabel) { seen.append(t.speakerLabel) }
        return seen
    }

    public var unacknowledged: [Int] { notChecked.subtracting(acknowledged).sorted() }
    public var canConfirm: Bool { state == .reviewing && unacknowledged.isEmpty && leaks.isEmpty }

    public func startReview() {
        if state == .unreviewed { state = .reviewing }
    }

    public func flags(inTurn i: Int) -> [Flag] {
        flags.filter { $0.turnIndex == i }.sorted { $0.range.location < $1.range.location }
    }

    public func addFlag(turn: Int, range: NSRange, category: PlaceholderCategory) {
        guard turn >= 0, turn < raw.count, range.length > 0,
            range.end <= (raw[turn].text as NSString).length
        else { return }
        reopen()
        let others = flags.filter { $0.turnIndex == turn && NSIntersectionRange($0.range, range).length > 0 }
        flags.removeAll { f in others.contains(where: { $0.id == f.id }) }
        let spans = [DetectionSpan(range: range, category: category, source: .manual)]
            + others.map { DetectionSpan(range: $0.range, category: $0.category, source: .manual, canonical: $0.canonical) }
        var merged = FlagMerger.merge(spans, turnIndex: turn)
        // A manual flag's category is what the uploader chose.
        for i in merged.indices { merged[i].category = category }
        flags += merged
    }

    public func removeFlag(_ id: UUID) {
        reopen()
        flags.removeAll { $0.id == id }
    }

    public func editFlag(_ id: UUID, range: NSRange? = nil, category: PlaceholderCategory? = nil) {
        guard let i = flags.firstIndex(where: { $0.id == id }) else { return }
        reopen()
        if let range, range.location >= 0, range.length > 0,
            range.end <= (raw[flags[i].turnIndex].text as NSString).length
        {
            let old = flags[i]
            let overlaps = flags.contains {
                $0.id != id && $0.turnIndex == old.turnIndex && NSIntersectionRange($0.range, range).length > 0
            }
            if overlaps {
                // Merge with the flags the new range runs into, as `addFlag`
                // does: `PlaceholderAssigner` skips a flag that starts inside
                // the previous one, which would publish its tail as original text.
                flags.remove(at: i)
                addFlag(turn: old.turnIndex, range: range, category: category ?? old.category)
                return
            }
            flags[i].range = range
        }
        if let category { flags[i].category = category }
        flags[i].sources.insert(.manual)
    }

    public func acknowledge(turn: Int) {
        if notChecked.contains(turn) { acknowledged.insert(turn) }
    }

    public func confirm() throws {
        guard state != .unreviewed else { throw AnonymizationError.notReviewing }
        guard unacknowledged.isEmpty else { throw AnonymizationError.unacknowledgedTurns(unacknowledged) }
        let remaining = leaks.count
        guard remaining == 0 else { throw AnonymizationError.originalTextRemains(remaining) }
        state = .confirmed
    }

    /// The anonymized transcript and placeholder list as currently flagged.
    public var result: AnonymizationResult {
        PlaceholderAssigner.assign(raw: raw, flags: flags, roles: roles)
    }

    /// Remaining original text in the anonymized output (blocks confirmation).
    public var leaks: [PublishCheck.Leak] { PublishCheck.findLeaks(in: result, title: title) }

    private func reopen() {
        if state == .confirmed { state = .reviewing }
    }
}
