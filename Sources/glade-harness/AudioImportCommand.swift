import ArgumentParser
import Foundation
import GladeImport
import GladeStore
import GladeTestSupport
import Speech

/// Runs on-device audio import (transcription + speaker separation +
/// alignment) and, given ground truth, scores speaker attribution and words.
struct AudioImportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "audio-import",
        abstract: "Import an audio file on the device and report turns, timing, and accuracy against ground truth.")

    @Argument(help: "Audio file.") var file: String = FixturePaths.fixtures.appending(path: "audio/two-speaker-interview.wav").path
    @Option(help: "Ground-truth JSON ({turns:[{speaker,text,start,end}]}); defaults to the file's .json sibling.")
    var truth: String?
    @Option(help: "Locale.") var locale = "en-US"
    @ArgumentParser.Flag(help: "Install the speech-recognition language files first if missing (downloads from Apple).")
    var installAssets = false
    @ArgumentParser.Flag(help: "Print every turn in full.") var verbose = false
    @ArgumentParser.Flag(help: "Only run speaker separation and print raw segments.") var segmentsOnly = false
    @Option(help: "Number of speakers if known (default: estimate).") var speakers: Int?
    @ArgumentParser.Flag(help: "Check sentence timing from the kept word times against the even-spread estimate.") var timing = false
    @Option(help: "Write this run's measurements as JSON to this path.") var json: String?

    struct Score: Encodable {
        var groundTruthTurns: Int
        var groundTruthSpeakers: Int
        /// Share of spoken time attributed to the right speaker, 0–1.
        var speakerAttribution: Double
        var wordsRecovered: Int
        var wordsInReference: Int
    }

    struct Report: Encodable {
        var file: String
        var locale: String
        var requestedSpeakers: Int?
        var audioSeconds: Double
        var transcriptionSeconds: Double
        var diarizationSeconds: Double
        var totalSeconds: Double
        var realTimeFactor: Double
        var turns: Int
        var speakersFound: Int
        var score: Score?
    }

    struct Truth: Decodable {
        struct Turn: Decodable {
            var speaker: String
            var text: String
            var start: Double
            var end: Double
        }
        var turns: [Turn]
    }

    func run() async throws {
        let url = URL(filePath: file)
        let loc = Locale(identifier: locale)
        if !(await Transcriber.assetsInstalled(locale: loc)) {
            guard installAssets else {
                throw HarnessError.message("Speech files for \(locale) are not installed. Rerun with --install-assets.")
            }
            guard let l = await Transcriber.supportedLocale(for: loc),
                let req = try await AssetInventory.assetInstallationRequest(supporting: [Transcriber.makeModule(locale: l)])
            else { throw HarnessError.message("No installation request available for \(locale).") }
            print("installing speech files for \(l.identifier)…")
            try await req.downloadAndInstall()
        }
        guard FluidDiarizer.modelsAvailable else { throw HarnessError.message("Bundled diarization models missing.") }
        if ProcessInfo.processInfo.environment["GLADE_DEBUG_WORDS"] != nil {
            let ws = try await Transcriber.transcribe(url, locale: loc)
            for (a, b) in zip(ws, ws.dropFirst()) where b.start - a.end > 0.15 {
                print(String(format: "  gap %.2f before %6.2f  \"%@\"", b.start - a.end, b.start, b.text))
            }
            print("  words: \(ws.count), first: \(ws.prefix(4).map { "\($0.text)[\(String(format: "%.2f-%.2f", $0.start, $0.end))]" })")
            return
        }
        if segmentsOnly {
            for s in try await FluidDiarizer().diarize(url, speakerCount: speakers) {
                print(String(format: "  %@ %6.2f–%6.2f", s.speaker, s.start, s.end))
            }
            return
        }

        let raw = FileManager.default.temporaryDirectory.appending(path: "glade-audio-\(UUID().uuidString)")
        let importer = AudioImporter(rawMediaDirectory: raw, locale: loc)
        let start = Date()
        let r = try await importer.importAudio(url, speakerCount: speakers)
        let total = Date().timeIntervalSince(start)
        defer { try? FileManager.default.removeItem(at: raw) }

        print("audio-import: \(url.lastPathComponent), \(String(format: "%.1f", r.duration)) s of audio")
        print("  turns: \(r.turns.count), speakers: \(r.speakerCount)")
        print("  transcription: \(fmt(r.transcriptionSeconds))  speaker separation: \(fmt(r.diarizationSeconds))  total: \(fmt(total))")
        let rtf = total / max(r.duration, 0.001)
        print(String(format: "  real-time factor: %.3f  (60-minute interview ≈ %.1f min; target ≤ 15 min)", rtf, rtf * 60))
        for t in r.turns {
            let text = verbose ? t.text : String(t.text.prefix(90)) + (t.text.count > 90 ? "…" : "")
            print(String(format: "    [%6.1f–%6.1f] %@: %@", t.startTime ?? 0, t.endTime ?? 0, t.speakerLabel, text))
        }

        if timing { reportTiming(r, raw: raw) }

        let truthPath = truth ?? url.deletingPathExtension().appendingPathExtension("json").path
        var result: Score?
        if let data = FileManager.default.contents(atPath: truthPath),
            let gt = try? JSONDecoder().decode(Truth.self, from: data)
        {
            result = score(r.turns, gt)
        }
        try writeReport(
            Report(
                file: url.lastPathComponent, locale: locale, requestedSpeakers: speakers, audioSeconds: r.duration,
                transcriptionSeconds: r.transcriptionSeconds, diarizationSeconds: r.diarizationSeconds,
                totalSeconds: total, realTimeFactor: rtf, turns: r.turns.count, speakersFound: r.speakerCount,
                score: result),
            command: "audio-import", to: json)
    }

    /// Sentence timing: reads the word-time sidecar, edits the text the way
    /// cleanup and anonymization do (a capitalized word becomes [PERSON_1], a
    /// word is corrected), aligns, and compares each sentence's start from real
    /// word times with the even-spread estimate used without them.
    func reportTiming(_ r: AudioImporter.Result, raw: URL) {
        guard let words = RecordingWords.read(recording: r.relativePath, in: raw) else {
            print("  timing: no word-time sidecar was written")
            return
        }
        var texts = r.turns.map(\.text)
        var edits = 0
        for i in texts.indices {
            var parts = texts[i].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            if let k = parts.indices.dropFirst().first(where: { parts[$0].first?.isUppercase == true && parts[$0].count > 3 }) {
                parts[k] = "[PERSON_1]"
                edits += 1
            }
            if parts.count > 6 { parts[parts.count / 2] = parts[parts.count / 2].uppercased() + "x"; edits += 1 }
            texts[i] = parts.joined(separator: " ")
        }
        let spans = WordTimingAligner.align(words: words, turns: texts)
        let written = texts.reduce(0) { $0 + WordTimingAligner.words(in: $1).count }
        let matched = spans.reduce(0) { $0 + $1.count }
        var diffs: [Double] = []
        var sentences = 0
        for (i, t) in r.turns.enumerated() {
            let real = SentenceTimer.sentences(text: texts[i], spans: spans[i], turnStart: t.startTime ?? 0, turnEnd: t.endTime ?? 0)
            let even = SentenceTimer.sentences(text: texts[i], spans: [], turnStart: t.startTime ?? 0, turnEnd: t.endTime ?? 0)
            sentences += real.count
            for (a, b) in zip(real, even) { diffs.append(abs(a.start - b.start)) }
        }
        let sorted = diffs.sorted()
        let mean = diffs.reduce(0, +) / Double(max(diffs.count, 1))
        print("  timing: \(words.count) recognized words; \(matched)/\(written) written words matched after \(edits) edits")
        print(String(format: "  timing: %d sentences; even-spread estimate off by mean %.2f s, median %.2f s, max %.2f s", sentences, mean,
            sorted.isEmpty ? 0 : sorted[sorted.count / 2], sorted.last ?? 0))
    }

    /// Speaker accuracy: time-weighted, after mapping each produced label to
    /// the true speaker it overlaps most. Words: LCS over normalized words.
    @discardableResult
    func score(_ turns: [RawTurn], _ gt: Truth) -> Score {
        func overlap(_ a: (Double, Double), _ b: (Double, Double)) -> Double { max(0, min(a.1, b.1) - max(a.0, b.0)) }
        var byLabel: [String: [String: Double]] = [:]
        for t in turns {
            for g in gt.turns {
                byLabel[t.speakerLabel, default: [:]][g.speaker, default: 0] +=
                    overlap((t.startTime ?? 0, t.endTime ?? 0), (g.start, g.end))
            }
        }
        let mapping = byLabel.mapValues { $0.max { $0.value < $1.value }?.key ?? "?" }
        var correct = 0.0
        var spoken = 0.0
        for t in turns {
            for g in gt.turns {
                let o = overlap((t.startTime ?? 0, t.endTime ?? 0), (g.start, g.end))
                spoken += o
                if mapping[t.speakerLabel] == g.speaker { correct += o }
            }
        }
        func words(_ s: String) -> [String] {
            s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
        }
        let ref = gt.turns.flatMap { words($0.text) }
        let hyp = turns.flatMap { words($0.text) }
        var dp = [Int](repeating: 0, count: hyp.count + 1)
        for r in ref {
            var prev = 0
            for j in 1...max(hyp.count, 1) where j <= hyp.count {
                let tmp = dp[j]
                dp[j] = r == hyp[j - 1] ? prev + 1 : max(dp[j], dp[j - 1])
                prev = tmp
            }
        }
        let lcs = dp.last ?? 0
        print("  ground truth: \(gt.turns.count) turns, \(Set(gt.turns.map(\.speaker)).count) speakers")
        print("  speaker mapping: " + mapping.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: ", "))
        print(String(format: "  speaker attribution (time-weighted): %.1f%%", 100 * correct / max(spoken, 0.001)))
        print(String(format: "  words recovered (LCS): %d/%d (%.1f%%)", lcs, ref.count, 100 * Double(lcs) / Double(max(ref.count, 1))))
        return Score(
            groundTruthTurns: gt.turns.count, groundTruthSpeakers: Set(gt.turns.map(\.speaker)).count,
            speakerAttribution: correct / max(spoken, 0.001), wordsRecovered: lcs, wordsInReference: ref.count)
    }
}
