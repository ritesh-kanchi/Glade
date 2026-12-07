import CoreData
import Foundation
import GladeStore

/// A stretch of one speaker turn with the codings that cover it.
public struct ExcerptMatch: Identifiable {
    public let turn: SpeakerTurn
    public let range: NSRange
    public let codings: [Coding]

    public var id: String { "\(turn.objectID.uriRepresentation())|\(range.location)|\(range.length)" }
    public var text: String {
        let ns = turn.text as NSString
        return ns.substring(with: NSIntersectionRange(range, NSRange(location: 0, length: ns.length)))
    }
    public var codes: [Code] {
        var seen: Set<NSManagedObjectID> = []
        return codings.compactMap(\.code).filter { seen.insert($0.objectID).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    public var coderIDs: [String] { Array(Set(codings.map(\.coderID))).sorted() }
    public var transcript: Transcript? { turn.transcript }
}

/// Finds excerpts by code, for the Codebook and Filter views.
public struct ExcerptQuery {
    public enum Match: String, CaseIterable, Sendable {
        /// Excerpts carrying any of the selected codes.
        case any
        /// Text where every selected code is applied (overlapping in one turn).
        case all
    }

    public var codes: Set<Code>
    public var match: Match
    /// Only codings by these coders (nil = everyone).
    public var coders: Set<String>?
    /// Only these transcripts (nil = all).
    public var transcripts: Set<Transcript>?

    public init(codes: Set<Code>, match: Match = .any, coders: Set<String>? = nil, transcripts: Set<Transcript>? = nil) {
        self.codes = codes
        self.match = match
        self.coders = coders
        self.transcripts = transcripts
    }

    /// Runs the query over a project. `isVisible` applies the Individual/All view.
    public func run(in project: Project, isVisible: (Coding) -> Bool = { _ in true }) -> [ExcerptMatch] {
        guard !codes.isEmpty else { return [] }
        var out: [ExcerptMatch] = []
        for transcript in project.orderedTranscripts where transcripts?.contains(transcript) ?? true {
            for turn in transcript.orderedTurns {
                let candidates = Array(turn.codings).filter { c in
                    guard !c.isDeleted, let code = c.code, codes.contains(code), c.range.length > 0, isVisible(c)
                    else { return false }
                    return coders?.contains(c.coderID) ?? true
                }
                guard !candidates.isEmpty else { continue }
                switch match {
                case .any: out += Self.anyMatches(turn, candidates)
                case .all: out += Self.allMatches(turn, candidates, codes: codes)
                }
            }
        }
        return out
    }

    /// One match per distinct range, listing every selected coding on it.
    static func anyMatches(_ turn: SpeakerTurn, _ codings: [Coding]) -> [ExcerptMatch] {
        Dictionary(grouping: codings) { $0.range }
            .map { ExcerptMatch(turn: turn, range: $0.key, codings: $0.value) }
            .sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
    }

    /// Regions of the turn where every selected code is applied.
    static func allMatches(_ turn: SpeakerTurn, _ codings: [Coding], codes: Set<Code>) -> [ExcerptMatch] {
        let byCode = Dictionary(grouping: codings) { $0.code!.objectID }
        guard byCode.count == codes.count else { return [] }
        let ordered = codes.sorted { $0.name < $1.name }.compactMap { byCode[$0.objectID] }
        var results: [NSRange: [Coding]] = [:]
        for seed in ordered[0] {
            var region = seed.range
            var used = [seed]
            for group in ordered.dropFirst() {
                let best = group.map { ($0, NSIntersectionRange(region, $0.range).length) }
                    .filter { $0.1 > 0 }.max { $0.1 < $1.1 }
                guard let (c, _) = best else {
                    region = NSRange(location: 0, length: 0)
                    break
                }
                region = NSIntersectionRange(region, c.range)
                used.append(c)
            }
            guard region.length > 0 else { continue }
            results[region, default: []] += used
        }
        return results.map { range, cs in
            var seen: Set<NSManagedObjectID> = []
            return ExcerptMatch(turn: turn, range: range, codings: cs.filter { seen.insert($0.objectID).inserted })
        }
        .sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
    }
}

// MARK: - Overlap breakdown

/// How many stretches of text carry each combination of the selected codes.
public struct OverlapCombination: Identifiable {
    /// The selected codes on these stretches, sorted by name.
    public let codes: [Code]
    /// Each maximal stretch of text carrying exactly `codes`.
    public let regions: [ExcerptMatch]

    public var id: String { codes.map { $0.objectID.uriRepresentation().absoluteString }.joined(separator: "|") }
    public var label: String { codes.map(\.name).joined(separator: " + ") }
    public var count: Int { regions.count }
}

extension ExcerptQuery {
    /// Splits every turn at the boundaries of the selected codings and groups
    /// each maximal stretch of text by the exact set of selected codes on it.
    /// A stretch with A and B counts once under "A + B", not under "A" or "B",
    /// so the counts add up to the number of distinct stretches.
    /// Ignores `match`: the breakdown always covers every combination.
    /// Sorted by count, largest first; ties put larger combinations first.
    public func overlapBreakdown(in project: Project, isVisible: (Coding) -> Bool = { _ in true }) -> [OverlapCombination] {
        guard !codes.isEmpty else { return [] }
        var groups: [Set<NSManagedObjectID>: (codes: [Code], regions: [ExcerptMatch])] = [:]
        for transcript in project.orderedTranscripts where transcripts?.contains(transcript) ?? true {
            for turn in transcript.orderedTurns {
                let length = (turn.text as NSString).length
                let candidates = Array(turn.codings).filter { c in
                    guard !c.isDeleted, let code = c.code, codes.contains(code), c.range.length > 0, isVisible(c)
                    else { return false }
                    return coders?.contains(c.coderID) ?? true
                }
                guard !candidates.isEmpty else { continue }
                var cuts = Set([0, length])
                for c in candidates {
                    cuts.insert(max(0, min(length, c.range.location)))
                    cuts.insert(max(0, min(length, c.range.location + c.range.length)))
                }
                let points = cuts.sorted()
                // Walk the segments, merging neighbors that carry the same codes.
                var open: (key: Set<NSManagedObjectID>, range: NSRange, codings: [Coding])?
                func flush() {
                    guard let o = open, !o.key.isEmpty else { return }
                    var seen: Set<NSManagedObjectID> = []
                    let codings = o.codings.filter { seen.insert($0.objectID).inserted }
                    let match = ExcerptMatch(turn: turn, range: o.range, codings: codings)
                    groups[o.key, default: (match.codes, [])].regions.append(match)
                }
                for (a, b) in zip(points, points.dropFirst()) where b > a {
                    let seg = NSRange(location: a, length: b - a)
                    let covering = candidates.filter { NSIntersectionRange($0.range, seg).length == seg.length }
                    let key = Set(covering.compactMap { $0.code?.objectID })
                    if let o = open, o.key == key, o.range.location + o.range.length == a {
                        open = (key, NSRange(location: o.range.location, length: b - o.range.location), o.codings + covering)
                    } else {
                        flush()
                        open = (key, seg, covering)
                    }
                }
                flush()
            }
        }
        return groups.values.map { OverlapCombination(codes: $0.codes, regions: $0.regions) }
            .sorted { ($0.count, $0.codes.count, $1.label) > ($1.count, $1.codes.count, $0.label) }
    }
}
