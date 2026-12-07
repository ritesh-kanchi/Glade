import Foundation
import GladeEmbeddings
import GladeShared
import GladeStore

/// Up to 12 codes nearest to a passage, each with a short key ("c1"...) used in
/// the prompt instead of a UUID. Keys outside the shortlist are rejected.
@MainActor
public struct Shortlist {
    public let entries: [(key: String, code: Code)]

    public init(codes: [Code]) {
        entries = codes.prefix(Instructions.shortlistSize).enumerated().map { ("c\($0.offset + 1)", $0.element) }
    }

    public func code(forKey key: String?) -> Code? {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty else {
            return nil
        }
        return entries.first { $0.key == key }?.code
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// Builds a shortlist from the vector index: the nearest non-merged codes
    /// to `text`. Falls back to alphabetical order if embedding fails.
    public static func make(
        for text: String, in project: Project, index: CodeVectorIndex?, excluding: Set<UUID> = []
    ) async -> Shortlist {
        let active = project.activeCodes.filter { !excluding.contains($0.id ?? UUID()) }
        guard let index,
            let matches = try? await index.nearest(
                toText: text, limit: Instructions.shortlistSize, excluding: excluding),
            !matches.isEmpty
        else { return Shortlist(codes: active) }
        let byID = Dictionary(active.compactMap { c in c.id.map { ($0, c) } }, uniquingKeysWith: { a, _ in a })
        let codes = matches.compactMap { byID[$0.codeID] }
        return Shortlist(codes: codes.isEmpty ? active : codes)
    }

    /// Appends the shortlist to a prompt: "c1 — Name: Definition" per line.
    func append(to prompt: inout SharedPrompt) {
        for (key, code) in entries {
            prompt.key(key)
            prompt.fixed(" = ")
            prompt.shared(.code(code))
            prompt.fixed("\n")
        }
    }
}
