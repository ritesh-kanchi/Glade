import CoreData
import Foundation
import os

/// IDs of records changed by a remote (iCloud) transaction.
public struct RemoteChanges: Sendable {
    public var turns: Set<NSManagedObjectID> = []
    public var codings: Set<NSManagedObjectID> = []
    public var notes: Set<NSManagedObjectID> = []
    public var codes: Set<NSManagedObjectID> = []
    public var isEmpty: Bool { turns.isEmpty && codings.isEmpty && notes.isEmpty && codes.isEmpty }
}

/// Reads persistent history after remote change notifications, skips Glade's own
/// transactions, and publishes changed IDs. Subscribers may only make writes
/// that give the same result on every device (merged-code relabeling,
/// re-anchoring); they must never create records.
public final class RemoteChangeObserver: @unchecked Sendable {
    public typealias Handler = @Sendable (RemoteChanges) -> Void

    private let controller: PersistenceController
    private let defaults: UserDefaults
    private var token: NSObjectProtocol?
    private var handlers: [Handler] = []
    private let queue = DispatchQueue(label: "glade.remote-changes")
    private static let log = Logger(subsystem: "edu.glade", category: "remote")

    public init(controller: PersistenceController, defaults: UserDefaults = .standard) {
        self.controller = controller
        self.defaults = defaults
    }

    public func subscribe(_ handler: @escaping Handler) {
        queue.sync { handlers.append(handler) }
    }

    public func start() {
        token = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: controller.container.persistentStoreCoordinator,
            queue: nil
        ) { [weak self] note in
            guard let self,
                let storeUUID = note.userInfo?[NSStoreUUIDKey] as? String
            else { return }
            self.queue.async { self.process(storeUUID: storeUUID) }
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }

    /// Processes history for one store synchronously (tests).
    func processForTesting(storeUUID: String) { queue.sync { process(storeUUID: storeUUID) } }

    private func tokenKey(_ storeUUID: String) -> String { "glade.historyToken.\(storeUUID)" }

    private func process(storeUUID: String) {
        let ctx = controller.newBackgroundContext()
        let changes: RemoteChanges = ctx.performAndWait {
            guard let store = controller.container.persistentStoreCoordinator.persistentStores
                .first(where: { $0.identifier == storeUUID }),
                store !== controller.localStore
            else { return RemoteChanges() }

            var last: NSPersistentHistoryToken?
            if let data = defaults.data(forKey: tokenKey(storeUUID)) {
                last = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: data)
            }
            let req = NSPersistentHistoryChangeRequest.fetchHistory(after: last)
            req.affectedStores = [store]
            guard let result = try? ctx.execute(req) as? NSPersistentHistoryResult,
                let transactions = result.result as? [NSPersistentHistoryTransaction]
            else { return RemoteChanges() }

            var out = RemoteChanges()
            for t in transactions where t.author != PersistenceController.transactionAuthor {
                for change in t.changes ?? [] where change.changeType != .delete {
                    switch change.changedObjectID.entity.name {
                    case "SpeakerTurn": out.turns.insert(change.changedObjectID)
                    case "Coding": out.codings.insert(change.changedObjectID)
                    case "Note": out.notes.insert(change.changedObjectID)
                    case "Code": out.codes.insert(change.changedObjectID)
                    default: break
                    }
                }
            }
            if let newToken = transactions.last?.token,
                let data = try? NSKeyedArchiver.archivedData(withRootObject: newToken, requiringSecureCoding: true)
            {
                defaults.set(data, forKey: tokenKey(storeUUID))
            }
            return out
        }
        guard !changes.isEmpty else { return }
        for h in handlers { h(changes) }
    }
}
