import CoreData
import Foundation
import GladeStore

/// The redefinition review queue (G11): every coding whose `seenRevision` is
/// below its code's `definitionRevision`. It is computed by query on every
/// device, so no device writes queue records, and a coding made offline under
/// an old definition appears once the new definition arrives.
public struct ReviewQueue {
    public struct Group: Identifiable {
        public let code: Code
        public let items: [Coding]
        public let latestChange: CodebookChange?
        public var id: NSManagedObjectID { code.objectID }
    }

    public enum Decision: Equatable {
        case keep
        case change(to: Code)
        case remove
    }

    let ctx: EditContext

    public init(_ ctx: EditContext) { self.ctx = ctx }

    public static func predicate(for project: Project) -> NSPredicate {
        NSPredicate(format: "code.project == %@ AND seenRevision < code.definitionRevision", project)
    }

    /// Queued codings in the project.
    public func items(in project: Project) -> [Coding] {
        ctx.context.fetchAll(
            Coding.self, Self.predicate(for: project),
            sort: [NSSortDescriptor(key: "createdAt", ascending: true)])
    }

    /// Queued codings grouped by code. Groups whose latest change was made by
    /// the current coder come first.
    public func groups(in project: Project) -> [Group] {
        let byCode = Dictionary(grouping: items(in: project)) { $0.code?.objectID }
        var groups: [Group] = byCode.compactMap { _, items in
            guard let code = items.first?.code else { return nil }
            let sorted = items.sorted {
                ($0.turn?.transcript?.title ?? "", $0.turn?.index ?? 0, $0.startOffset)
                    < ($1.turn?.transcript?.title ?? "", $1.turn?.index ?? 0, $1.startOffset)
            }
            return Group(code: code, items: sorted, latestChange: RedefinitionService.latestChange(of: code))
        }
        let me = ctx.coderID
        groups.sort { a, b in
            let am = a.latestChange?.authorCoderID == me
            let bm = b.latestChange?.authorCoderID == me
            if am != bm { return am }
            return a.code.name.localizedCaseInsensitiveCompare(b.code.name) == .orderedAscending
        }
        return groups
    }

    /// The assistant suggestion for a coding's current revision, if any.
    public static func currentSuggestion(for coding: Coding) -> Proposal? {
        let rev = coding.code?.definitionRevision ?? 0
        return coding.suggestions.filter { $0.forRevision == rev }.max {
            ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast)
        }
    }

    /// Keep, change, or remove one queued coding. Deciding sets `seenRevision`
    /// to the current revision and deletes the item's suggestion.
    public func decide(_ coding: Coding, _ decision: Decision, save: Bool = true) throws {
        let editor = CodingEditor(ctx)
        switch decision {
        case .keep: try editor.markReviewed(coding, save: save)
        case .change(let code): try editor.changeCode(coding, to: code, save: save)
        case .remove: try editor.remove(coding, save: save)
        }
    }

    /// Applies suggestions in a group: keeps codings marked "still fits",
    /// changes codings marked "no longer fits" that have a suggested code, and
    /// leaves every other item in the queue. Returns the number decided.
    @discardableResult
    public func applySuggestions(in group: Group) throws -> Int {
        var decided = 0
        guard let project = group.code.project else { return 0 }
        for coding in group.items {
            guard let p = Self.currentSuggestion(for: coding) else { continue }
            switch p.verdict {
            case .stillFits:
                try decide(coding, .keep, save: false)
                decided += 1
            case .noLongerFits:
                if let target = project.code(id: p.suggestedCodeID), !target.isMerged {
                    try decide(coding, .change(to: target), save: false)
                    decided += 1
                }
            case .modelDeclined:
                continue
            }
        }
        try ctx.save()
        return decided
    }
}
