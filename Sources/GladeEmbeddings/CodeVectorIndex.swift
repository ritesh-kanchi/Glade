import CoreData
import Foundation
import GladeStore

/// The text that makes up one code's vector, captured from Core Data on the
/// context's queue so vectors can be computed in the background.
public struct CodeSnapshot: Sendable, Equatable {
    public let id: UUID
    public let definition: String
    public let recentCodingTexts: [String]

    public init(id: UUID, definition: String, recentCodingTexts: [String]) {
        self.id = id
        self.definition = definition
        self.recentCodingTexts = recentCodingTexts
    }

    /// A code's definition and the text of its 10 most recently created codings.
    /// Returns nil for merged codes.
    public static func make(_ code: Code) -> CodeSnapshot? {
        guard let id = code.id, !code.isMerged else { return nil }
        let recent = code.codings
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
            .prefix(10)
            .map(\.quotedText)
            .filter { !$0.isEmpty }
        let def = code.definition.isEmpty ? code.name : "\(code.name). \(code.definition)"
        return CodeSnapshot(id: id, definition: def, recentCodingTexts: Array(recent))
    }
}

/// In-memory code vectors (TD4). Nothing is stored; vectors are recomputed at
/// launch and when a code's definition or codings change.
public actor CodeVectorIndex {
    public struct Match: Sendable, Equatable {
        public let codeID: UUID
        public let score: Float
    }

    private let provider: any EmbeddingProvider
    private var vectors: [UUID: [Float]] = [:]
    private var snapshots: [UUID: CodeSnapshot] = [:]

    public init(provider: any EmbeddingProvider) { self.provider = provider }

    public var count: Int { vectors.count }
    public var modelID: String { provider.modelID }

    /// Replaces every vector. Codes absent from `snapshots` are dropped.
    public func rebuild(_ snapshots: [CodeSnapshot]) async {
        var next: [UUID: [Float]] = [:]
        for s in snapshots {
            if Task.isCancelled { return }
            if let v = vector(for: s) { next[s.id] = v }
            await Task.yield()
        }
        vectors = next
        self.snapshots = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.id, $0) })
    }

    /// Recomputes one code's vector if its inputs changed.
    public func update(_ snapshot: CodeSnapshot) {
        if snapshots[snapshot.id] == snapshot, vectors[snapshot.id] != nil { return }
        snapshots[snapshot.id] = snapshot
        vectors[snapshot.id] = vector(for: snapshot)
    }

    public func remove(_ id: UUID) {
        vectors[id] = nil
        snapshots[id] = nil
    }

    public func embed(_ text: String) throws -> [Float] { try provider.embed(text) }

    /// The `limit` codes nearest to `vector` by cosine similarity.
    public func nearest(to vector: [Float], limit: Int, excluding: Set<UUID> = []) -> [Match] {
        vectors.compactMap { id, v -> Match? in
            excluding.contains(id) ? nil : Match(codeID: id, score: VectorMath.cosine(vector, v))
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.codeID.uuidString < $1.codeID.uuidString }
        .prefix(limit)
        .map { $0 }
    }

    /// Embeds `text` and returns the nearest codes.
    public func nearest(toText text: String, limit: Int, excluding: Set<UUID> = []) throws -> [Match] {
        nearest(to: try provider.embed(text), limit: limit, excluding: excluding)
    }

    /// Mean of the definition's vector and the vectors of the recent codings.
    func vector(for s: CodeSnapshot) -> [Float]? {
        let texts = [s.definition] + s.recentCodingTexts
        let vs = texts.compactMap { try? provider.embed($0) }
        return VectorMath.mean(vs)
    }
}
