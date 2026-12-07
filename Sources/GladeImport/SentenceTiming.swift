import Foundation
import GladeStore

/// A stretch of a turn's text (UTF-16 range) matched to recognized words.
public struct TimedSpan: Sendable, Equatable {
    public let range: NSRange
    public let start: Double
    public let end: Double

    public init(range: NSRange, start: Double, end: Double) {
        self.range = range
        self.start = start
        self.end = end
    }
}

/// A sentence of a turn with its time in the recording.
public struct TimedSentence: Sendable, Equatable {
    /// UTF-16 range in the turn's text, including trailing spaces.
    public let range: NSRange
    public let start: Double
    public let end: Double
}

/// Matches the transcriber's words to the published turn text, so sentences
/// can be timed from real word times.
///
/// The turn text can differ from what was recognized: cleanup fixes words and
/// moves them between turns, anonymization swaps names for placeholders, and
/// coders edit turns after publishing. Rather than track offsets through every
/// edit, this lines the two word sequences up with a diff each time it runs.
/// Words that still match carry their times; the rest are interpolated.
public enum WordTimingAligner {
    /// Normalized form used for matching: lowercase letters and digits only,
    /// so "Don't," matches "dont" and punctuation changes don't matter.
    static func normalize(_ s: Substring) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The words of `text` with their UTF-16 ranges.
    public static func words(in text: String) -> [(token: String, range: NSRange)] {
        let ns = text as NSString
        var out: [(String, NSRange)] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { sub, range, _, _ in
            guard let sub else { return }
            let token = normalize(Substring(sub))
            if !token.isEmpty { out.append((token, range)) }
        }
        return out
    }

    /// Recognized words as tokens. A recognizer token holding several words
    /// ("I'm going") is split, sharing its time span by length.
    static func tokens(_ words: [WordTiming]) -> [(token: String, start: Double, end: Double)] {
        var out: [(String, Double, Double)] = []
        for w in words {
            let parts = Self.words(in: w.text)
            guard !parts.isEmpty else { continue }
            let total = Double(parts.reduce(0) { $0 + $1.token.count })
            var t = w.start
            for p in parts {
                let d = (w.end - w.start) * Double(p.token.count) / max(total, 1)
                out.append((p.token, t, t + d))
                t += d
            }
        }
        return out
    }

    /// For each turn, the stretches of its text matched to a recognized word.
    public static func align(words: [WordTiming], turns: [String]) -> [[TimedSpan]] {
        let recognized = tokens(words)
        var written: [(turn: Int, token: String, range: NSRange)] = []
        for (i, text) in turns.enumerated() {
            written += Self.words(in: text).map { (i, $0.token, $0.range) }
        }
        var out = Array(repeating: [TimedSpan](), count: turns.count)
        guard !recognized.isEmpty, !written.isEmpty else { return out }

        let diff = written.map(\.token).difference(from: recognized.map(\.token))
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // What remains on both sides is the same sequence, in order.
        var i = 0
        var j = 0
        while i < recognized.count, j < written.count {
            if removed.contains(i) { i += 1; continue }
            if inserted.contains(j) { j += 1; continue }
            let w = written[j]
            out[w.turn].append(TimedSpan(range: w.range, start: recognized[i].start, end: recognized[i].end))
            i += 1
            j += 1
        }
        return out
    }
}

/// Times each sentence of a turn.
public enum SentenceTimer {
    /// A sentence starts at the time of its position in the turn, read off a
    /// piecewise-linear map through the matched words (`spans`) and the turn's
    /// start and end. With no matched words this is the turn's time spread
    /// evenly over its text. A sentence ends where the next one starts.
    public static func sentences(text: String, spans: [TimedSpan], turnStart: Double, turnEnd: Double) -> [TimedSentence] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        var ranges: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.bySentences, .substringNotRequired]) {
            _, _, enclosing, _ in ranges.append(enclosing)
        }
        guard !ranges.isEmpty else { return [] }

        // Anchors (offset, time), increasing in both.
        var anchors: [(Double, Double)] = spans.sorted { $0.range.location < $1.range.location }
            .map { (Double($0.range.location), $0.start) }
        let length = Double(ns.length)
        if turnEnd > turnStart {
            if (anchors.first?.0 ?? 1) > 0, turnStart <= (anchors.first?.1 ?? .infinity) { anchors.insert((0, turnStart), at: 0) }
            if (anchors.last?.0 ?? 0) < length, turnEnd >= (anchors.last?.1 ?? -.infinity) { anchors.append((length, turnEnd)) }
        } else if let last = spans.max(by: { $0.end < $1.end }), (anchors.last?.0 ?? 0) < length {
            anchors.append((length, last.end))
        }
        var monotonic: [(Double, Double)] = []
        for a in anchors where monotonic.last.map({ a.0 > $0.0 && a.1 >= $0.1 }) ?? true { monotonic.append(a) }
        guard monotonic.count >= 2 else { return [] }

        func time(at offset: Double) -> Double {
            if offset <= monotonic[0].0 { return monotonic[0].1 }
            for (a, b) in zip(monotonic, monotonic.dropFirst()) where offset <= b.0 {
                return a.1 + (b.1 - a.1) * (offset - a.0) / (b.0 - a.0)
            }
            return monotonic[monotonic.count - 1].1
        }

        // Start at the sentence's first word, not at leading spaces.
        let starts = ranges.map { r -> Double in
            let first = spans.first { $0.range.location >= r.location && $0.range.location < r.end }
            return first?.start ?? time(at: Double(r.location))
        }
        let end = monotonic[monotonic.count - 1].1
        return ranges.indices.map { k in
            TimedSentence(range: ranges[k], start: starts[k], end: k + 1 < ranges.count ? max(starts[k], starts[k + 1]) : max(starts[k], end))
        }
    }
}
