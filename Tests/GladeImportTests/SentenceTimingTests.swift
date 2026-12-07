import Foundation
import GladeStore
import Testing

@testable import GladeImport

/// One recognizer token per word, `step` seconds apart, starting at `t0`.
private func recognized(_ text: String, from t0: Double = 0, step: Double = 0.5) -> [WordTiming] {
    text.split(separator: " ").enumerated().map { i, w in
        WordTiming(text: (i == 0 ? "" : " ") + w, start: t0 + Double(i) * step, end: t0 + Double(i) * step + step * 0.8)
    }
}

@Suite struct SentenceTimingTests {
    @Test func alignsThroughCleanupEditsPlaceholdersAndMovedWords() {
        // Recognized: "hi my name is marcus bell i teach stats okay so tell me more"
        let words = recognized("hi my name is marcus bell i teach stats okay so tell me more")
        // Published: name anonymized, "stats" corrected, "okay" moved to the next turn.
        let turns = ["Hi, my name is [PERSON_1]. I teach statistics.", "Okay. So tell me more."]
        let spans = WordTimingAligner.align(words: words, turns: turns)
        let first = spans[0].map { (turns[0] as NSString).substring(with: $0.range) }
        #expect(first == ["Hi", "my", "name", "is", "I", "teach"])
        #expect(spans[0][4].start == 3.0)  // "i" was the 7th recognized word
        let second = spans[1].map { (turns[1] as NSString).substring(with: $0.range) }
        #expect(second == ["Okay", "So", "tell", "me", "more"])
        #expect(spans[1][0].start == 4.5)
    }

    @Test func splitsMultiWordTokensAndIgnoresPunctuation() {
        let words = [WordTiming(text: "I'm going", start: 0, end: 1), WordTiming(text: " home.", start: 1, end: 1.5)]
        let spans = WordTimingAligner.align(words: words, turns: ["I’m going home"])
        #expect(spans[0].count == 3)
        #expect(spans[0][1].start > 0 && spans[0][1].start < 1)
        #expect(spans[0][2].start == 1)
    }

    @Test func sentencesStartAtTheirFirstMatchedWord() {
        let text = "Hi, my name is [PERSON_1]. I teach statistics."
        let words = recognized("hi my name is marcus bell i teach stats", from: 10)
        let spans = WordTimingAligner.align(words: words, turns: [text])[0]
        let s = SentenceTimer.sentences(text: text, spans: spans, turnStart: 10, turnEnd: 14.5)
        #expect(s.count == 2)
        #expect(s[0].start == 10)
        #expect(s[1].start == 13)  // "I" at 10 + 6 × 0.5
        #expect(s[0].end == s[1].start)
        #expect(s[1].end == 14.5)
    }

    @Test func withoutWordsSentencesSpreadEvenlyOverTheTurn() {
        let text = "One two. Three four."
        let s = SentenceTimer.sentences(text: text, spans: [], turnStart: 0, turnEnd: 20)
        #expect(s.count == 2)
        #expect(s[0].start == 0)
        #expect(abs(s[1].start - 20 * 9 / 20) < 0.001)  // "Three" at offset 9 of 20
        #expect(SentenceTimer.sentences(text: text, spans: [], turnStart: 0, turnEnd: 0).isEmpty)
    }

    @Test func sidecarRoundTripsAndIsRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let words = recognized("a b c")
        try RecordingWords.write(words, recording: "rec.m4a", in: dir)
        #expect(RecordingWords.read(recording: "rec.m4a", in: dir) == words)
        RecordingWords.remove(recording: "rec.m4a", in: dir)
        #expect(RecordingWords.read(recording: "rec.m4a", in: dir) == nil)
    }

    @Test func alignsAnHourLongInterviewQuickly() {
        // ~9,000 words, with every 40th word changed and turns of 60 words.
        let vocab = ["data", "students", "course", "we", "they", "really", "think", "the", "a", "spreadsheet", "trust", "policy"]
        let n = 9_000
        let words = (0..<n).map { i in WordTiming(text: " " + vocab[(i * 7 + i / 13) % vocab.count], start: Double(i) * 0.4, end: Double(i) * 0.4 + 0.3) }
        var written = words.map { $0.text.trimmingCharacters(in: .whitespaces) }
        for i in stride(from: 0, to: n, by: 40) { written[i] = "[PERSON_1]" }
        let turns = stride(from: 0, to: n, by: 60).map { written[$0..<min($0 + 60, n)].joined(separator: " ") }
        let clock = ContinuousClock()
        var spans: [[TimedSpan]] = []
        let elapsed = clock.measure { spans = WordTimingAligner.align(words: words, turns: turns) }
        #expect(spans.flatMap { $0 }.count == n - n / 40)
        #expect(elapsed < .seconds(1), "took \(elapsed)")
        print("align 9000 words: \(elapsed)")
    }
}
