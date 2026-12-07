import Foundation
import GladeStore

/// A transcribed word (or token) with its time range, in seconds. `text`
/// keeps any leading space or punctuation the recognizer attached, so joining
/// tokens reproduces the transcript.
public struct TranscribedWord: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }

    public var midpoint: Double { (start + end) / 2 }
}

/// Who spoke when, from the diarizer. `speaker` is the diarizer's own ID.
public struct SpeakerSegment: Sendable, Equatable {
    public var speaker: String
    public var start: Double
    public var end: Double

    public init(speaker: String, start: Double, end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }

    func contains(_ t: Double) -> Bool { t >= start && t <= end }
    func overlap(_ s: Double, _ e: Double) -> Double { max(0, min(end, e) - max(start, s)) }
    func distance(to t: Double) -> Double { t < start ? start - t : (t > end ? t - end : 0) }
}

/// Aligns two timelines into speaker turns (design, Data flow step 4):
/// - each word goes to the segment containing its midpoint;
/// - a word whose midpoint is in no segment goes to the nearest segment;
/// - a word in overlapping segments goes to the segment with the larger
///   overlap with the word; ties go to the earlier segment;
/// - consecutive words from one speaker form a speaker turn.
/// Speakers are labeled "Speaker 1", "Speaker 2", ... by first appearance.
///
/// Then, unless `pauseThreshold` is nil, utterance smoothing: words are grouped
/// into utterances separated by pauses of at least `pauseThreshold` seconds.
/// Inside an utterance, a run of words given to a different speaker than the
/// utterance's time-weighted majority is relabeled to the majority when the run
/// is shorter than `maxFlipSeconds`. Speakers rarely change without a pause, and
/// the diarizer's errors cluster at its analysis-window boundaries mid-utterance
/// (see DESIGN.md, Platform findings); longer runs are kept so quick exchanges survive.
public enum TurnAligner {
    public static let defaultPauseThreshold = 0.5
    public static let maxFlipSeconds = 3.0

    public static func speaker(for w: TranscribedWord, in segments: [SpeakerSegment]) -> Int? {
        guard !segments.isEmpty else { return nil }
        let containing = segments.indices.filter { segments[$0].contains(w.midpoint) }
        if containing.count == 1 { return containing[0] }
        if containing.count > 1 {
            return containing.max { a, b in
                let oa = segments[a].overlap(w.start, w.end)
                let ob = segments[b].overlap(w.start, w.end)
                if oa != ob { return oa < ob }
                // Tie: prefer the earlier segment (so the later one is "smaller").
                return segments[a].start > segments[b].start || (segments[a].start == segments[b].start && a > b)
            }
        }
        return segments.indices.min { a, b in
            let da = segments[a].distance(to: w.midpoint)
            let db = segments[b].distance(to: w.midpoint)
            return da != db ? da < db : segments[a].start < segments[b].start
        }
    }

    /// How well a diarization agrees with the transcript's pauses: +1 for each
    /// pause (≥ `pauseThreshold`) where the speaker changes, −1 for each speaker
    /// change without a pause. Used to pick the best of several diarization
    /// runs, since FluidAudio's forced-speaker-count clustering starts k-means
    /// from a random seed and sometimes collapses two voices into one.
    public static func pauseConsistency(
        words: [TranscribedWord], segments: [SpeakerSegment], pauseThreshold: Double = defaultPauseThreshold
    ) -> Int {
        let sorted = segments.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        let who = words.map { w in speaker(for: w, in: sorted).map { sorted[$0].speaker } }
        var score = 0
        for i in 1..<max(1, words.count) where who[i] != who[i - 1] {
            score += words[i].start - words[i - 1].end >= pauseThreshold ? 1 : -1
        }
        return score
    }

    /// Groups word indices into utterances split at pauses ≥ `threshold`.
    static func utterances(_ words: [TranscribedWord], threshold: Double) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        var out: [Range<Int>] = []
        var start = 0
        for i in 1..<max(1, words.count) where words[i].start - words[i - 1].end >= threshold {
            out.append(start..<i)
            start = i
        }
        out.append(start..<words.count)
        return out
    }

    public static func align(
        words: [TranscribedWord], segments: [SpeakerSegment], pauseThreshold: Double? = defaultPauseThreshold
    ) -> [RawTurn] {
        let sorted = segments.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        // 1. Per-word rule.
        var who: [String?] = words.map { w in speaker(for: w, in: sorted).map { sorted[$0].speaker } }
        // 2. Utterance smoothing.
        if let pauseThreshold {
            for u in utterances(words, threshold: pauseThreshold) {
                var weight: [String: Double] = [:]
                var firstSeen: [String: Int] = [:]
                for i in u {
                    guard let s = who[i] else { continue }
                    weight[s, default: 0] += max(words[i].end - words[i].start, 0.01)
                    if firstSeen[s] == nil { firstSeen[s] = i }
                }
                guard let best = weight.max(by: { a, b in
                    a.value != b.value ? a.value < b.value : firstSeen[a.key]! > firstSeen[b.key]!
                })?.key else { continue }
                // Relabel short minority runs only.
                var i = u.lowerBound
                while i < u.upperBound {
                    var j = i
                    while j + 1 < u.upperBound, who[j + 1] == who[i] { j += 1 }
                    if who[i] != best, words[j].end - words[i].start < maxFlipSeconds {
                        for k in i...j { who[k] = best }
                    }
                    i = j + 1
                }
            }
        }
        var labels: [String: String] = [:]
        func label(_ diarizerID: String) -> String {
            if let l = labels[diarizerID] { return l }
            let l = "Speaker \(labels.count + 1)"
            labels[diarizerID] = l
            return l
        }
        var turns: [RawTurn] = []
        for (i, w) in words.enumerated() {
            let who = who[i].map(label) ?? "Speaker 1"
            if var last = turns.last, last.speakerLabel == who {
                last.text += w.text
                last.endTime = w.end
                turns[turns.count - 1] = last
            } else {
                turns.append(RawTurn(speakerLabel: who, text: w.text, startTime: w.start, endTime: w.end))
            }
        }
        return turns.compactMap { t in
            var t = t
            t.text = t.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.text.isEmpty ? nil : t
        }
    }
}
