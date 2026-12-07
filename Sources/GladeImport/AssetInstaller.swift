import Foundation
import NaturalLanguage
import Observation
import Speech

/// At first launch, asks macOS to install the `NLContextualEmbedding` assets
/// (and, from Phase 3, the speech-recognition assets). Import is disabled until
/// done. The downloads come from Apple; no interview data is sent (G2).
@MainActor
@Observable
public final class AssetInstaller {
    public enum State: Equatable {
        case checking
        case downloading
        case ready
        case failed(String)
    }

    public static let notice = "Downloading language files from Apple (no interview data is sent)."

    public private(set) var state: State = .checking
    public var isReady: Bool { state == .ready }
    let language: NLLanguage

    public private(set) var speechState: State = .checking
    public var isSpeechReady: Bool { speechState == .ready }
    let speechLocale: Locale

    public init(language: NLLanguage = .english, speechLocale: Locale = Locale(identifier: "en-US")) {
        self.language = language
        self.speechLocale = speechLocale
    }

    /// Phase 3: speech-recognition files for audio import. Reserves the locale
    /// and, if the files are not on this device, asks the system to install them.
    public func installSpeech() async {
        guard let locale = await Transcriber.supportedLocale(for: speechLocale) else {
            speechState = .failed("On-device transcription does not support \(speechLocale.identifier).")
            return
        }
        if await Transcriber.assetsInstalled(locale: locale) {
            speechState = .ready
            return
        }
        speechState = .downloading
        do {
            if let req = try await AssetInventory.assetInstallationRequest(
                supporting: [Transcriber.makeModule(locale: locale)])
            {
                try await req.downloadAndInstall()
            }
            speechState = await Transcriber.assetsInstalled(locale: locale)
                ? .ready : .failed("The speech files could not be installed.")
        } catch {
            speechState = .failed(error.localizedDescription)
        }
    }

    public func install() async {
        guard let embedding = NLContextualEmbedding(language: language) else {
            state = .failed("On-device embeddings are not available for this language.")
            return
        }
        if embedding.hasAvailableAssets {
            state = .ready
            return
        }
        state = .downloading
        do {
            let result = try await embedding.requestAssets()
            state = result == .available ? .ready : .failed("The language files could not be installed.")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
