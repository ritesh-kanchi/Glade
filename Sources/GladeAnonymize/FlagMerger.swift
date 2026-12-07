import Foundation
import GladeStore

/// A flagged span in one turn, ready for the uploader to review.
public struct Flag: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var turnIndex: Int
    public var range: NSRange
    public var category: PlaceholderCategory
    public var sources: Set<DetectorKind>
    public var canonical: String?

    public init(
        id: UUID = UUID(), turnIndex: Int, range: NSRange, category: PlaceholderCategory,
        sources: Set<DetectorKind>, canonical: String? = nil
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.range = range
        self.category = category
        self.sources = sources
        self.canonical = canonical
    }
}

/// Combines overlapping spans into one. The category is the first of person,
/// place, organization, other that any detector gave.
public enum FlagMerger {
    public static func merge(_ spans: [DetectionSpan], turnIndex: Int) -> [Flag] {
        let sorted = spans.filter { $0.range.length > 0 }.sorted {
            ($0.range.location, -$0.range.length) < ($1.range.location, -$1.range.length)
        }
        var out: [Flag] = []
        for s in sorted {
            if var last = out.last, NSIntersectionRange(last.range, s.range).length > 0 {
                last.range = NSUnionRange(last.range, s.range)
                if s.category.priority < last.category.priority { last.category = s.category }
                last.sources.insert(s.source)
                if last.canonical == nil { last.canonical = s.canonical }
                out[out.count - 1] = last
            } else {
                out.append(
                    Flag(
                        turnIndex: turnIndex, range: s.range, category: s.category, sources: [s.source],
                        canonical: s.canonical))
            }
        }
        return out
    }
}
