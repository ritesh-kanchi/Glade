import CloudKit
import CoreData
import Foundation
import GladeStore
import os

/// Phase 2: invitation-only CKShare per project with read-write participants.
/// Works only in `.cloudKit` mode; in other modes `isAvailable` is false and the
/// app works unshared.
public struct ProjectSharing: Sendable {
    let controller: PersistenceController
    private static let log = Logger(subsystem: "edu.glade", category: "sharing")

    public init(controller: PersistenceController) { self.controller = controller }

    public var isAvailable: Bool {
        if case .cloudKit = controller.mode { return true }
        return false
    }

    /// The CloudKit container the stores mirror to, for the system sharing UI.
    public var cloudKitContainer: CKContainer? {
        guard case .cloudKit(_, let id) = controller.mode else { return nil }
        return CKContainer(identifier: id)
    }

    private var container: NSPersistentCloudKitContainer? {
        isAvailable ? controller.container as? NSPersistentCloudKitContainer : nil
    }

    /// The project's share, if it has one (as owner or participant).
    public func existingShare(for project: Project) -> CKShare? {
        guard let container else { return nil }
        return (try? container.fetchShares(matching: [project.objectID]))?[project.objectID]
    }

    /// Creates an invitation-only share titled with the project name. Only the
    /// owner can share a project; a participant manages the owner's share.
    public func createShare(for project: Project) async throws -> CKShare {
        guard let container else { throw CKError(.notAuthenticated) }
        guard controller.isOwner(of: project) else { throw SharingError.notOwner }
        let (_, share, _) = try await container.share([project], to: nil)
        share[CKShare.SystemFieldKey.title] = project.name as CKRecordValue
        share.publicPermission = .none
        // `share(_:to:)` has already saved the share; save the title and
        // permission too, or invitations arrive untitled.
        return try await container.persistUpdatedShare(share, in: controller.privateStore)
    }

    /// Fetches the existing share, or creates an invitation-only share.
    public func share(_ project: Project) async throws -> (CKShare, CKContainer) {
        guard let ck = cloudKitContainer else { throw CKError(.notAuthenticated) }
        if let existing = existingShare(for: project) { return (existing, ck) }
        return (try await createShare(for: project), ck)
    }

    /// Accepts share metadata into the shared store.
    public func accept(_ metadata: CKShare.Metadata) async throws {
        guard let container else { throw CKError(.notAuthenticated) }
        try await container.acceptShareInvitations(from: [metadata], into: controller.sharedStore)
    }

    /// Records changes the system sharing UI saved (participants, permissions),
    /// so the store's copy of the share matches the server.
    public func didSave(_ share: CKShare) async {
        guard let container, let store = share.isOwnedByCurrentUser ? controller.privateStore : controller.sharedStore
        else { return }
        do { _ = try await container.persistUpdatedShare(share, in: store) } catch {
            Self.log.error("Could not record share changes: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// After the sharing UI stops a share. When a participant leaves ("Remove
    /// Me"), their copy of the project is removed from this device; the owner's
    /// data stays in their private store.
    public func didStopSharing(_ share: CKShare) async throws {
        guard let container, !share.isOwnedByCurrentUser else { return }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            container.purgeObjectsAndRecordsInZone(with: share.recordID.zoneID, in: controller.sharedStore) { _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    public func participants(of project: Project) -> [CKShare.Participant] {
        existingShare(for: project)?.participants ?? []
    }

    /// Names for everyone this device shares projects with, keyed by CloudKit
    /// user record name (the coder ID that participant's codings carry). The
    /// current user is left out; `CoderIdentity` already calls them "You".
    public func participantNames() -> [String: String] {
        guard let container else { return [:] }
        var names: [String: String] = [:]
        for store in [controller.privateStore, controller.sharedStore] {
            guard let store, let shares = try? container.fetchShares(in: store) else { continue }
            for participant in shares.flatMap(\.participants) {
                guard let id = participant.userIdentity.userRecordID?.recordName,
                    id != CKCurrentUserDefaultName,
                    let name = Self.name(of: participant.userIdentity)
                else { continue }
                names[id] = name
            }
        }
        return names
    }

    /// A person's name, falling back to the email or phone they were invited by.
    static func name(of identity: CKUserIdentity) -> String? {
        if let parts = identity.nameComponents {
            let name = PersonNameComponentsFormatter.localizedString(from: parts, style: .default)
            if !name.isEmpty { return name }
        }
        return identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber
    }
}

private extension CKShare {
    var isOwnedByCurrentUser: Bool { currentUserParticipant?.role == .owner }
}

public enum SharingError: Error, Equatable, LocalizedError {
    case notOwner

    public var errorDescription: String? {
        switch self {
        case .notOwner: "Only the project owner can share it or delete it. To stop seeing a project shared with you, open Share and choose Remove Me."
        }
    }
}

/// Holds share invitations the system delivers before the app is ready to
/// accept them (an invitation can launch the app), then hands each to the
/// handler once one is set.
@MainActor
public final class ShareInbox {
    public static let shared = ShareInbox()

    private var pending: [CKShare.Metadata] = []

    public init() {}

    public var handler: ((CKShare.Metadata) -> Void)? {
        didSet {
            guard let handler else { return }
            let waiting = pending
            pending = []
            waiting.forEach(handler)
        }
    }

    public func receive(_ metadata: CKShare.Metadata) {
        if let handler { handler(metadata) } else { pending.append(metadata) }
    }

    public var pendingCount: Int { pending.count }
}
