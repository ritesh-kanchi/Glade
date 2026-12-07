import Foundation
import NaturalLanguage

/// Turns text into a fixed-length vector, on the device (TD4).
public protocol EmbeddingProvider: Sendable {
    var modelID: String { get }
    func embed(_ text: String) throws -> [Float]
}

public enum EmbeddingError: Error, LocalizedError {
    case unavailable
    case assetsMissing
    case failed

    public var errorDescription: String? {
        switch self {
        case .unavailable: "On-device embeddings are not available for this language."
        case .assetsMissing: "The on-device language files have not been installed yet."
        case .failed: "The text could not be embedded."
        }
    }
}

/// `NLContextualEmbedding`, mean of its token vectors. Assets must be installed
/// first (see `AssetInstaller` in GladeImport); this type never downloads.
public final class ContextualEmbeddingProvider: EmbeddingProvider, @unchecked Sendable {
    private let embedding: NLContextualEmbedding
    private let lock = NSLock()
    private var loaded = false

    public init(language: NLLanguage = .english) throws {
        guard let e = NLContextualEmbedding(language: language) else { throw EmbeddingError.unavailable }
        embedding = e
    }

    public var modelID: String { "\(embedding.modelIdentifier)#\(embedding.revision)" }
    public var hasAssets: Bool { embedding.hasAvailableAssets }

    /// Asks the system to install the embedding assets. Downloads come from Apple;
    /// no project data is sent.
    public func requestAssets() async throws {
        if embedding.hasAvailableAssets { return }
        let result = try await embedding.requestAssets()
        guard result == .available else { throw EmbeddingError.assetsMissing }
    }

    public func embed(_ text: String) throws -> [Float] {
        try lock.withLock {
            guard embedding.hasAvailableAssets else { throw EmbeddingError.assetsMissing }
            if !loaded {
                try embedding.load()
                loaded = true
            }
            let result = try embedding.embeddingResult(for: text, language: nil)
            var sum = [Double](repeating: 0, count: embedding.dimension)
            var n = 0
            result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
                for (i, v) in vector.enumerated() where i < sum.count { sum[i] += v }
                n += 1
                return true
            }
            guard n > 0 else { throw EmbeddingError.failed }
            return sum.map { Float($0 / Double(n)) }
        }
    }
}

/// A deterministic bag-of-words embedding (feature hashing). Used by tests and
/// the harness on machines without the embedding assets.
public struct HashingEmbeddingProvider: EmbeddingProvider {
    public let dimension: Int
    public init(dimension: Int = 256) { self.dimension = dimension }
    public var modelID: String { "hashing-\(dimension)" }

    static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "with", "is", "are", "was", "were",
        "it", "that", "this", "i", "we", "they", "you", "my", "our", "be", "as", "at", "by", "but", "so",
    ]

    public func embed(_ text: String) throws -> [Float] {
        var v = [Float](repeating: 0, count: dimension)
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for w in words where !Self.stopwords.contains(w) {
            let stem = w.count > 5 ? String(w.prefix(5)) : w
            var h: UInt64 = 1_469_598_103_934_665_603
            for b in stem.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
            v[Int(h % UInt64(dimension))] += 1
        }
        return v
    }
}

public enum VectorMath {
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var na: Float = 0
        var nb: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }

    public static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var out = [Float](repeating: 0, count: first.count)
        for v in vectors where v.count == out.count {
            for i in 0..<v.count { out[i] += v[i] }
        }
        let n = Float(vectors.count)
        return out.map { $0 / n }
    }
}
