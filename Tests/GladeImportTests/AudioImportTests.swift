import Foundation
import GladeStore
import Testing

@testable import GladeImport

/// Words "w0 w1 ..." of `dur` seconds each, with `gapsAfter[i]` seconds of
/// silence after word i (default 0.05).
func words(_ n: Int, start: Double = 0, dur: Double = 0.3, gapsAfter: [Int: Double] = [:]) -> [TranscribedWord] {
    var t = start
    var out: [TranscribedWord] = []
    for i in 0..<n {
        out.append(TranscribedWord(text: (i == 0 ? "" : " ") + "w\(i)", start: t, end: t + dur))
        t += dur + (gapsAfter[i] ?? 0.05)
    }
    return out
}

@Suite struct TurnAlignerRuleTests {
    let segA = SpeakerSegment(speaker: "A", start: 0, end: 2)
    let segB = SpeakerSegment(speaker: "B", start: 3, end: 5)

    @Test func wordGoesToSegmentContainingItsMidpoint() {
        let w = TranscribedWord(text: "x", start: 1.8, end: 2.1)  // midpoint 1.95 in A
        #expect(TurnAligner.speaker(for: w, in: [segA, segB]) == 0)
    }

    @Test func wordOutsideEverySegmentGoesToNearest() {
        let w = TranscribedWord(text: "x", start: 2.7, end: 2.9)  // midpoint 2.8: 0.8 from A, 0.2 from B
        #expect(TurnAligner.speaker(for: w, in: [segA, segB]) == 1)
    }

    @Test func overlappingSegmentsPreferLargerOverlapThenEarlier() {
        let a = SpeakerSegment(speaker: "A", start: 0, end: 2)
        let b = SpeakerSegment(speaker: "B", start: 1, end: 4)
        // Word 1.0–2.0: overlap A 1.0, B 1.0 → tie → earlier (A).
        #expect(TurnAligner.speaker(for: .init(text: "x", start: 1.0, end: 2.0), in: [a, b]) == 0)
        // Word 1.4–2.4: overlap A 0.6, B 1.0 → B.
        #expect(TurnAligner.speaker(for: .init(text: "x", start: 1.4, end: 2.4), in: [a, b]) == 1)
    }

    @Test func noSegmentsMeansOneSpeaker() {
        let turns = TurnAligner.align(words: words(4), segments: [])
        #expect(turns.count == 1)
        #expect(turns[0].speakerLabel == "Speaker 1")
        #expect(turns[0].text == "w0 w1 w2 w3")
    }

    @Test func consecutiveWordsFormTurnsLabeledByFirstAppearance() {
        // Pauses between the groups so smoothing leaves them alone.
        let ws = words(6, gapsAfter: [2: 1.0])
        let lastStart = ws[3].start
        let segs = [
            SpeakerSegment(speaker: "spk_7", start: 0, end: ws[2].end),
            SpeakerSegment(speaker: "spk_2", start: lastStart, end: ws[5].end),
        ]
        let turns = TurnAligner.align(words: ws, segments: segs)
        #expect(turns.map(\.speakerLabel) == ["Speaker 1", "Speaker 2"])
        #expect(turns.map(\.text) == ["w0 w1 w2", "w3 w4 w5"])
        #expect(turns[0].startTime == 0)
        #expect(turns[1].startTime == lastStart)
        #expect(turns[1].endTime == ws[5].end)
    }
}

@Suite struct UtteranceSmoothingTests {
    /// The diarizer's real failure (DESIGN.md, Platform findings): a turn crossing an analysis
    /// window edge has its first ~2 s given to the other speaker.
    @Test func shortWindowEdgeErrorInsideAnUtteranceIsCorrected() {
        // Interviewer: words 0–3; pause; participant: words 4–23 (no pauses).
        let ws = words(24, gapsAfter: [3: 0.8])
        let edge = ws[9].end  // diarizer flips at an arbitrary mid-utterance point
        let segs = [
            SpeakerSegment(speaker: "I", start: 0, end: edge),  // wrongly covers participant words 4–9
            SpeakerSegment(speaker: "P", start: edge, end: ws[23].end),
        ]
        let raw = TurnAligner.align(words: ws, segments: segs, pauseThreshold: nil)
        #expect(raw.count == 2)
        #expect(raw[0].text.hasSuffix("w9"))  // without smoothing: wrong boundary

        let smoothed = TurnAligner.align(words: ws, segments: segs)
        #expect(smoothed.count == 2)
        #expect(smoothed[0].text == "w0 w1 w2 w3")
        #expect(smoothed[1].text.hasPrefix("w4"))
    }

    @Test func longRunsWithoutAPauseAreKept() {
        // Two speakers trade 4-second stretches with no pause: not an error to fix.
        let ws = words(26, dur: 0.3)  // ~9 s, no pauses
        let mid = ws[13].start
        let segs = [
            SpeakerSegment(speaker: "A", start: 0, end: mid),
            SpeakerSegment(speaker: "B", start: mid, end: ws[25].end),
        ]
        let turns = TurnAligner.align(words: ws, segments: segs)
        #expect(turns.count == 2)
    }

    @Test func utterancesSplitAtPausesOnly() {
        let ws = words(6, gapsAfter: [1: 0.5, 3: 0.49])
        #expect(TurnAligner.utterances(ws, threshold: 0.5) == [0..<2, 2..<6])
        #expect(TurnAligner.utterances([], threshold: 0.5).isEmpty)
    }
}

@MainActor
@Suite struct CleanupSessionTests {
    func session() -> CleanupSession {
        CleanupSession(turns: [
            RawTurn(speakerLabel: "Speaker 1", text: "How are you doing", startTime: 0, endTime: 2),
            RawTurn(speakerLabel: "Speaker 2", text: "today? I am fine thanks", startTime: 2, endTime: 5),
            RawTurn(speakerLabel: "Speaker 1", text: "Great.", startTime: 5, endTime: 6),
        ])
    }

    @Test func moveFirstWordToPreviousTurn() {
        let s = session()
        s.moveFirstWordToPrevious(1)
        #expect(s.turns[0].text == "How are you doing today?")
        #expect(s.turns[1].text == "I am fine thanks")
    }

    @Test func moveLastWordToNextTurn() {
        let s = session()
        s.moveLastWordToNext(0)
        #expect(s.turns[0].text == "How are you")
        #expect(s.turns[1].text == "doing today? I am fine thanks")
    }

    @Test func reassigningASpeakerMergesNeighbors() {
        let s = session()
        s.setSpeaker(1, "Speaker 1")
        #expect(s.turns.count == 1)
        #expect(s.turns[0].text == "How are you doing today? I am fine thanks Great.")
        #expect(s.turns[0].endTime == 6)
    }

    @Test func splitAfterASentenceGivesTheRestToAnotherSpeaker() {
        let s = CleanupSession(turns: [
            RawTurn(speakerLabel: "Speaker 1", text: "Hi there. How are you?", startTime: 0, endTime: 4),
            RawTurn(speakerLabel: "Speaker 2", text: "Fine. And where do tools come in? We use them a lot.", startTime: 4, endTime: 10),
        ])
        #expect(s.sentences(1) == ["Fine.", "And where do tools come in?", "We use them a lot."])
        // The interviewer's question was folded into the participant's turn.
        s.split(1, afterSentence: 0, speaker: "Speaker 1")
        s.split(2, afterSentence: 0, speaker: "Speaker 2")
        #expect(s.turns.map(\.speakerLabel) == ["Speaker 1", "Speaker 2", "Speaker 1", "Speaker 2"])
        #expect(s.turns.map(\.text) == ["Hi there. How are you?", "Fine.", "And where do tools come in?", "We use them a lot."])
        #expect((s.turns[1].endTime ?? 0) > 4 && (s.turns[1].endTime ?? 0) < (s.turns[2].endTime ?? 0))
        // Splitting after the last sentence does nothing.
        s.split(3, afterSentence: 0, speaker: "Speaker 1")
        #expect(s.turns.count == 4)
    }

    @Test func renameAndMergeAndEmptyTurnsDropped() {
        let s = session()
        s.renameSpeaker("Speaker 2", to: "Interviewer")
        #expect(s.speakerLabels == ["Speaker 1", "Interviewer"])
        s.mergeWithPrevious(2)
        #expect(s.turns.count == 2)
        #expect(s.turns[1].text.hasSuffix("thanks Great."))
        s.setText(1, "")
        s.setSpeaker(0, "Speaker 1")  // triggers normalization
        #expect(s.turns.count == 1)
        // Out-of-range operations are ignored.
        s.moveFirstWordToPrevious(0)
        s.moveLastWordToNext(0)
        s.mergeWithPrevious(9)
        #expect(s.turns.count == 1)
    }
}

@Suite struct DiarizerBundleTests {
    @Test func bundledModelsArePresentAndPLDAParses() throws {
        #expect(FluidDiarizer.modelsAvailable)
        let dir = try #require(FluidDiarizer.modelsDirectory)
        let psi = try FluidDiarizer.loadPLDAPsi(dir.appending(path: "plda-parameters.json"))
        #expect(psi.count > 0)
        let allFinite = psi.allSatisfy { $0.isFinite }
        #expect(allFinite)
    }

    @Test func invalidPLDAFileIsRejected() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "bad-plda-\(UUID().uuidString).json")
        try Data(#"{"tensors":{}}"#.utf8).write(to: url)
        #expect(throws: AudioImportError.self) { _ = try FluidDiarizer.loadPLDAPsi(url) }
    }

    @Test func importerRemovesItsCopyWhenTheAudioIsUnreadable() async throws {
        let raw = FileManager.default.temporaryDirectory.appending(path: "glade-raw-\(UUID().uuidString)")
        let notAudio = FileManager.default.temporaryDirectory.appending(path: "not-audio-\(UUID().uuidString).wav")
        try Data("not audio".utf8).write(to: notAudio)
        await #expect(throws: (any Error).self) {
            _ = try await AudioImporter(rawMediaDirectory: raw).importAudio(notAudio)
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: raw.path)) ?? []
        #expect(left.isEmpty)
    }
}
