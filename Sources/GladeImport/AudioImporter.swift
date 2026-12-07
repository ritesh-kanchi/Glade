import AVFoundation
import Foundation
import GladeStore
import Observation

/// Audio import (CUJ 1, G2): copy the recording into the never-synced raw-media
/// folder, transcribe and separate speakers on the device in parallel, and align
/// the two timelines into speaker turns. Sends no interview data anywhere.
public struct AudioImporter: Sendable {
    public enum Stage: String, Sendable { case copying, transcribing, separatingSpeakers, aligning }

    public struct Result: Sendable {
        public var turns: [RawTurn]
        /// Path of the copied audio, relative to the raw-media folder.
        public var relativePath: String
        public var duration: Double
        public var speakerCount: Int
        public var transcriptionSeconds: Double
        public var diarizationSeconds: Double
    }

    let rawMediaDirectory: URL
    let diarizer: any Diarizing
    let locale: Locale
    /// Diarization runs when the speaker count is known (see `importAudio`).
    public var diarizationRuns = 3

    public init(rawMediaDirectory: URL, diarizer: any Diarizing = FluidDiarizer(), locale: Locale = Locale(identifier: "en-US")) {
        self.rawMediaDirectory = rawMediaDirectory
        self.diarizer = diarizer
        self.locale = locale
    }

    public static let supportedExtensions: Set<String> = ["m4a", "wav", "aif", "aiff", "caf", "mp3", "mp4", "mov"]

    public func importAudio(
        _ source: URL, speakerCount: Int? = nil, progress: (@Sendable (Stage, Double) -> Void)? = nil
    ) async throws -> Result {
        progress?(.copying, 0)
        try FileManager.default.createDirectory(at: rawMediaDirectory, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let relativePath = "\(UUID().uuidString).\(ext)"
        let copy = rawMediaDirectory.appending(path: relativePath)
        try FileManager.default.copyItem(at: source, to: copy)
        do {
            let file = try AVAudioFile(forReading: copy)
            let duration = Double(file.length) / file.processingFormat.sampleRate

            // With a known speaker count, FluidAudio re-clusters with randomly
            // seeded k-means, so run it several times and keep the run that
            // agrees best with the transcript's pauses.
            let runs = speakerCount == nil ? 1 : diarizationRuns
            async let words: ([TranscribedWord], Double) = timed {
                try await Transcriber.transcribe(copy, locale: locale) { progress?(.transcribing, $0) }
            }
            async let candidates: ([[SpeakerSegment]], Double) = timed {
                var out: [[SpeakerSegment]] = []
                for i in 0..<runs {
                    progress?(.separatingSpeakers, Double(i) / Double(runs))
                    out.append(try await diarizer.diarize(copy, speakerCount: speakerCount))
                }
                progress?(.separatingSpeakers, 1)
                return out
            }
            let (w, tt) = try await words
            let (all, dt) = try await candidates
            // Transcription and speaker separation may not notice cancellation
            // themselves; stop here so the catch below removes the copy.
            try Task.checkCancellation()
            if ProcessInfo.processInfo.environment["GLADE_DEBUG_DIARIZATION"] != nil {
                for c in all {
                    print("  candidate: \(Set(c.map(\.speaker)).count) speakers, \(c.count) segments, score \(TurnAligner.pauseConsistency(words: w, segments: c))")
                }
            }
            let s = all.enumerated().max { a, b in
                let sa = TurnAligner.pauseConsistency(words: w, segments: a.element)
                let sb = TurnAligner.pauseConsistency(words: w, segments: b.element)
                return sa != sb ? sa < sb : a.offset > b.offset
            }?.element ?? []
            progress?(.aligning, 0)
            // Keep the word times next to the recording, so playback can follow
            // sentence by sentence (see WordTimingAligner).
            try RecordingWords.write(
                w.map { WordTiming(text: $0.text, start: $0.start, end: $0.end) },
                recording: relativePath, in: rawMediaDirectory)
            let turns = TurnAligner.align(words: w, segments: s)
            progress?(.aligning, 1)
            return Result(
                turns: turns, relativePath: relativePath, duration: duration,
                speakerCount: Set(turns.map(\.speakerLabel)).count, transcriptionSeconds: tt, diarizationSeconds: dt)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            RecordingWords.remove(recording: relativePath, in: rawMediaDirectory)
            throw error
        }
    }

    /// Removes a copied recording that was never published.
    public func discard(_ relativePath: String) {
        try? FileManager.default.removeItem(at: rawMediaDirectory.appending(path: relativePath))
        RecordingWords.remove(recording: relativePath, in: rawMediaDirectory)
    }

    /// Transcribes an already-stored recording again to recover word times
    /// (for interviews imported before word times were kept). Writes only the
    /// sidecar; the published text is not touched.
    public static func retime(
        recording relativePath: String, in rawMediaDirectory: URL, locale: Locale = Locale(identifier: "en-US"),
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [WordTiming] {
        let url = rawMediaDirectory.appending(path: relativePath)
        let words = try await Transcriber.transcribe(url, locale: locale, progress: progress)
            .map { WordTiming(text: $0.text, start: $0.start, end: $0.end) }
        try RecordingWords.write(words, recording: relativePath, in: rawMediaDirectory)
        return words
    }
}

private func timed<T: Sendable>(_ body: () async throws -> T) async throws -> (T, Double) {
    let start = Date()
    let v = try await body()
    return (v, Date().timeIntervalSince(start))
}

/// Cleanup before anonymization (design, Data flow step 5): fix text, correct a
/// turn's speaker, move a word to the previous or next turn, merge turns. All
/// local; nothing here is shared.
@MainActor
@Observable
public final class CleanupSession {
    public private(set) var turns: [RawTurn]

    public init(turns: [RawTurn]) { self.turns = turns }

    public var speakerLabels: [String] {
        var seen: [String] = []
        for t in turns where !seen.contains(t.speakerLabel) { seen.append(t.speakerLabel) }
        return seen
    }

    public func setText(_ i: Int, _ text: String) {
        guard turns.indices.contains(i) else { return }
        turns[i].text = text
    }

    /// Reassigns a turn to another speaker, merging with same-speaker neighbors.
    public func setSpeaker(_ i: Int, _ label: String) {
        guard turns.indices.contains(i) else { return }
        turns[i].speakerLabel = label
        normalize()
    }

    /// Renames a speaker everywhere (for example "Speaker 2" → "Dana").
    public func renameSpeaker(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        for i in turns.indices where turns[i].speakerLabel == old { turns[i].speakerLabel = n }
        normalize()
    }

    public func moveFirstWordToPrevious(_ i: Int) {
        guard i > 0, turns.indices.contains(i) else { return }
        let (word, rest) = Self.splitFirstWord(turns[i].text)
        guard !word.isEmpty else { return }
        turns[i - 1].text = Self.join(turns[i - 1].text, word)
        turns[i].text = rest
        normalize()
    }

    public func moveLastWordToNext(_ i: Int) {
        guard turns.indices.contains(i), i + 1 < turns.count else { return }
        let (rest, word) = Self.splitLastWord(turns[i].text)
        guard !word.isEmpty else { return }
        turns[i + 1].text = Self.join(word, turns[i + 1].text)
        turns[i].text = rest
        normalize()
    }

    /// The turn's sentences, for choosing a split point.
    public func sentences(_ i: Int) -> [String] {
        guard turns.indices.contains(i) else { return [] }
        var out: [String] = []
        let text = turns[i].text
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { s, _, _, _ in
            if let s, !s.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append(s.trimmingCharacters(in: .whitespaces))
            }
        }
        return out
    }

    /// Splits a turn after its `afterSentence`-th sentence (0-based) and gives
    /// the remainder to `speaker`. Times are divided in proportion to length.
    public func split(_ i: Int, afterSentence k: Int, speaker: String) {
        let parts = sentences(i)
        guard turns.indices.contains(i), k >= 0, k + 1 < parts.count else { return }
        let head = parts[...k].joined(separator: " ")
        let tail = parts[(k + 1)...].joined(separator: " ")
        var first = turns[i]
        var second = turns[i]
        first.text = head
        second.text = tail
        second.speakerLabel = speaker
        if let s = first.startTime, let e = first.endTime, e > s {
            let cut = s + (e - s) * Double(head.count) / Double(max(1, head.count + tail.count))
            first.endTime = cut
            second.startTime = cut
        }
        turns.replaceSubrange(i...i, with: [first, second])
        normalize()
    }

    public func mergeWithPrevious(_ i: Int) {
        guard i > 0, turns.indices.contains(i) else { return }
        turns[i - 1].text = Self.join(turns[i - 1].text, turns[i].text)
        turns[i - 1].endTime = turns[i].endTime ?? turns[i - 1].endTime
        turns.remove(at: i)
    }

    /// Drops empty turns and merges consecutive turns by the same speaker.
    func normalize() {
        var out: [RawTurn] = []
        for t in turns where !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if var last = out.last, last.speakerLabel == t.speakerLabel {
                last.text = Self.join(last.text, t.text)
                last.endTime = t.endTime ?? last.endTime
                out[out.count - 1] = last
            } else {
                out.append(t)
            }
        }
        turns = out
    }

    static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces)
        let b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    static func splitFirstWord(_ s: String) -> (String, String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let sp = t.firstIndex(where: \.isWhitespace) else { return (t, "") }
        return (String(t[..<sp]), String(t[sp...]).trimmingCharacters(in: .whitespaces))
    }

    static func splitLastWord(_ s: String) -> (String, String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let sp = t.lastIndex(where: \.isWhitespace) else { return ("", t) }
        return (String(t[..<sp]).trimmingCharacters(in: .whitespaces), String(t[t.index(after: sp)...]))
    }
}
