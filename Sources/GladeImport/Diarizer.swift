import CoreML
import FluidAudio
import Foundation

/// Speaker separation: who spoke when.
public protocol Diarizing: Sendable {
    /// `speakerCount` is the number of speakers if the researcher knows it
    /// (for example 2 for a one-on-one interview); nil estimates it.
    func diarize(_ url: URL, speakerCount: Int?) async throws -> [SpeakerSegment]
}

/// FluidAudio's offline pipeline (pyannote Community-1 segmentation, WeSpeaker
/// embeddings, VBx clustering), with Core ML models bundled in GladeImport.
///
/// Glade loads the bundled models itself and hands them to FluidAudio through
/// `OfflineDiarizerModels(...)`/`initialize(models:)`. It never calls
/// `prepareModels()` or `OfflineDiarizerModels.load(...)`, which download
/// missing files, so import cannot reach the network (G2).
public final class FluidDiarizer: Diarizing, @unchecked Sendable {
    public static var modelsDirectory: URL? {
        Bundle.module.url(forResource: "DiarizationModels", withExtension: nil)
    }

    static let modelNames = ["Segmentation", "FBank", "Embedding", "PldaRho"]

    private let lock = NSLock()
    private var models: OfflineDiarizerModels?

    public init() {}

    /// True when every bundled model file is present.
    public static var modelsAvailable: Bool {
        guard let dir = modelsDirectory else { return false }
        let fm = FileManager.default
        return modelNames.allSatisfy { fm.fileExists(atPath: dir.appending(path: "\($0).mlmodelc").path) }
            && fm.fileExists(atPath: dir.appending(path: "plda-parameters.json").path)
    }

    func loadedModels() throws -> OfflineDiarizerModels {
        if let m = lock.withLock({ models }) { return m }
        guard Self.modelsAvailable, let dir = Self.modelsDirectory else {
            throw AudioImportError.diarizationModelsMissing
        }
        let start = Date()
        func load(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = units
            cfg.allowLowPrecisionAccumulationOnGPU = true
            return try MLModel(contentsOf: dir.appending(path: "\(name).mlmodelc"), configuration: cfg)
        }
        let models: OfflineDiarizerModels
        do {
            models = OfflineDiarizerModels(
                segmentationModel: try load("Segmentation", .all),
                fbankModel: try load("FBank", .cpuOnly),
                embeddingModel: try load("Embedding", .all),
                pldaRhoModel: try load("PldaRho", .all),
                pldaPsi: try Self.loadPLDAPsi(dir.appending(path: "plda-parameters.json")),
                compilationDuration: Date().timeIntervalSince(start))
        } catch let e as AudioImportError {
            throw e
        } catch {
            throw AudioImportError.diarizationFailed(error.localizedDescription)
        }
        lock.withLock { self.models = models }
        return models
    }

    public func diarize(_ url: URL, speakerCount: Int? = nil) async throws -> [SpeakerSegment] {
        var config = OfflineDiarizerConfig.default
        if let speakerCount, speakerCount > 0 { config.clustering.numSpeakers = speakerCount }
        let m = OfflineDiarizerManager(config: config)
        m.initialize(models: try loadedModels())
        do {
            let result = try await m.process(url)
            return result.segments.map {
                SpeakerSegment(
                    speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
            }
        } catch {
            throw AudioImportError.diarizationFailed(error.localizedDescription)
        }
    }

    /// Reads the PLDA psi tensor (float32, base64) from plda-parameters.json.
    static func loadPLDAPsi(_ url: URL) throws -> [Double] {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let tensors = root["tensors"] as? [String: Any],
            let psi = tensors["psi"] as? [String: Any],
            let b64 = psi["data_base64"] as? String,
            let decoded = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]),
            decoded.count >= MemoryLayout<Float>.size
        else { throw AudioImportError.diarizationFailed("invalid PLDA parameters") }
        var floats = [Float](repeating: 0, count: decoded.count / MemoryLayout<Float>.size)
        _ = floats.withUnsafeMutableBytes { decoded.copyBytes(to: $0) }
        return floats.map(Double.init)
    }
}
