import CoreData
import Foundation
import GladeCodebook
import GladeStore

/// Each coder's Notices tab: what others did to their work.
public struct NoticeFeed {
    public struct Notices {
        /// My codings in the review queue for a change made by someone else.
        public var queuedByOthers: [Coding] = []
        /// Removals of my codings by someone else.
        public var removals: [CodingRemoval] = []
        /// My codings edited by someone else since I last opened the tab.
        public var editedByOthers: [Coding] = []
        /// My codings and notes that need to be placed again.
        public var needsAttentionCodings: [Coding] = []
        public var needsAttentionNotes: [Note] = []

        public var count: Int {
            queuedByOthers.count + removals.count + editedByOthers.count + needsAttentionCodings.count
                + needsAttentionNotes.count
        }
    }

    let ctx: EditContext
    let defaults: UserDefaults

    public init(_ ctx: EditContext, defaults: UserDefaults = .standard) {
        self.ctx = ctx
        self.defaults = defaults
    }

    private func lastOpenedKey(_ project: Project) -> String {
        "glade.noticesOpened.\(project.id?.uuidString ?? "")"
    }

    public func markOpened(_ project: Project, at date: Date = Date()) {
        defaults.set(date, forKey: lastOpenedKey(project))
    }

    public func notices(for project: Project) -> Notices {
        let me = ctx.coderID
        var n = Notices()
        let mine = ctx.context.fetchAll(
            Coding.self, NSPredicate(format: "code.project == %@ AND coderID == %@", project, me))
        n.queuedByOthers = mine.filter {
            guard $0.isQueued, let code = $0.code, let change = RedefinitionService.latestChange(of: code) else {
                return false
            }
            return change.authorCoderID != me
        }
        n.removals = project.removals.filter { $0.creatorCoderID == me && $0.removedByCoderID != me }
            .sorted { ($0.removedAt ?? .distantPast) > ($1.removedAt ?? .distantPast) }
        let since = defaults.object(forKey: lastOpenedKey(project)) as? Date ?? .distantPast
        n.editedByOthers = mine.filter {
            $0.lastEditedByCoderID != me && !$0.lastEditedByCoderID.isEmpty && ($0.lastEditedAt ?? .distantPast) > since
        }
        n.needsAttentionCodings = mine.filter(\.needsReanchor)
        n.needsAttentionNotes = ctx.context.fetchAll(
            Note.self,
            NSPredicate(
                format: "turn.transcript.project == %@ AND authorCoderID == %@ AND needsReanchor == YES", project, me))
        return n
    }
}
