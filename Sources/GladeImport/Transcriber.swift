import AVFoundation
import CoreMedia
import Foundation
import Speech

public enum AudioImportError: Error, LocalizedError, Equatable {
    case unsupportedLocale(String)
    case speechAssetsMissing(String)
    case unreadableAudio(String)
    case diarizationModelsMissing
    case diarizationFailed(String)
    case transcriptionFailed(String)
    case noSpeech

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let l): "On-device transcription does not support \(l) on this device."
        case .speechAssetsMissing(let l):
            "The speech-recognition files for \(l) are not installed on this device yet. Glade installs them at launch; try again when that finishes."
        case .unreadableAudio(let f): "\"\(f)\" could not be read as audio."
        case .diarizationModelsMissing: "The bundled speaker-separation models are missing from this build."
        case .diarizationFailed(let why): "Speaker separation failed: \(why)"
        case .transcriptionFailed(let why): "Transcription failed: \(why)"
        case .noSpeech: "No speech was found in the recording."
        }
    }
}

/// On-device transcription with SpeechAnalyzer + SpeechTranscriber (TD3). Returns
/// tokens with time ranges. If the language files are missing it returns an
/// error and never starts a download (downloads happen only in AssetInstaller).
public enum Transcriber {
    public static func makeModule(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    /// The supported locale equivalent to `locale`, if any.
    public static func supportedLocale(for locale: Locale) async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    /// Reserves the locale for this app. Speech assets installed system-wide
    /// report `.supported` (not `.installed`) to a process until it reserves the
    /// locale. Reserving does not download anything.
    @discardableResult
    public static func reserve(_ locale: Locale) async -> Bool {
        if await AssetInventory.reservedLocales.contains(where: { $0.identifier == locale.identifier }) { return true }
        return (try? await AssetInventory.reserve(locale: locale)) ?? false
    }

    public static func assetsInstalled(locale: Locale) async -> Bool {
        guard let l = await supportedLocale(for: locale) else { return false }
        await reserve(l)
        return await AssetInventory.status(forModules: [makeModule(locale: l)]) == .installed
    }

    public static func transcribe(
        _ url: URL, locale requested: Locale = Locale(identifier: "en-US"),
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [TranscribedWord] {
        guard let locale = await supportedLocale(for: requested) else {
            throw AudioImportError.unsupportedLocale(requested.identifier)
        }
        let module = makeModule(locale: locale)
        await reserve(locale)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw AudioImportError.speechAssetsMissing(locale.identifier)
        }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            throw AudioImportError.unreadableAudio(url.lastPathComponent)
        }
        let duration = Double(file.length) / file.processingFormat.sampleRate

        let collector = Task { () -> [TranscribedWord] in
            var words: [TranscribedWord] = []
            for try await result in module.results {
                for run in result.text.runs {
                    let text = String(result.text[run.range].characters)
                    guard !text.isEmpty else { continue }
                    if let r = run.audioTimeRange {
                        words.append(
                            TranscribedWord(
                                text: text, start: r.start.seconds, end: (r.start + r.duration).seconds))
                    } else if var last = words.popLast() {
                        // Untimed text (e.g. punctuation) joins the previous token.
                        last.text += text
                        words.append(last)
                    }
                }
                if duration > 0 { progress?(min(1, result.range.end.seconds / duration)) }
            }
            return words
        }

        do {
            let analyzer = SpeechAnalyzer(modules: [module])
            try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        } catch {
            collector.cancel()
            throw AudioImportError.transcriptionFailed(error.localizedDescription)
        }
        let words = try await collector.value
        progress?(1)
        guard !words.isEmpty else { throw AudioImportError.noSpeech }
        return words.sorted { $0.start < $1.start }
    }
}
