import CloudKit
import CoreData
import GladeCollab
import GladeStore

/// iCloud sharing: joining projects others share, sharing your own, and
/// naming the people you share with.
extension AppModel {
    var sharing: ProjectSharing { ProjectSharing(controller: controller) }

    /// Accept invitations from the share inbox, and refresh participant names
    /// whenever an iCloud import finishes (new participants, a joined project).
    func startSharingHandlers() {
        ShareInbox.shared.handler = { [weak self] metadata in self?.acceptShare(metadata) }
        NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: controller.container, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event,
                event.type == .import, event.endDate != nil
            else { return }
            MainActor.assumeIsolated { self?.refreshParticipantNames() }
        }
    }

    /// Show participants by name rather than "Coder 1a2b".
    func refreshParticipantNames() {
        for (id, name) in sharing.participantNames() {
            identity.registerDisplayName(name, for: id)
        }
    }

    func acceptShare(_ metadata: CKShare.Metadata) {
        Task {
            do {
                try await sharing.accept(metadata)
                sharingRevision &+= 1
                refreshParticipantNames()
            } catch {
                sharingError = "Glade couldn’t join the shared project. \(error.localizedDescription)"
            }
        }
    }

    /// Creates the share for a project this user owns. Takes the object ID so
    /// the system sharing UI can call it from its preparation handler.
    func createShare(for projectID: NSManagedObjectID) async throws -> CKShare {
        guard let project = try? controller.viewContext.existingObject(with: projectID) as? Project else {
            throw CocoaError(.fileNoSuchFile)
        }
        let share = try await sharing.createShare(for: project)
        sharingRevision &+= 1
        return share
    }

    /// The sharing UI saved participant or permission changes.
    func shareDidSave(_ share: CKShare) async {
        await sharing.didSave(share)
        sharingRevision &+= 1
        refreshParticipantNames()
    }

    /// The sharing UI stopped sharing (owner) or left the share (participant).
    func shareDidStop(_ share: CKShare) async {
        do { try await sharing.didStopSharing(share) } catch {
            sharingError = "Glade couldn’t remove the shared project from this device. \(error.localizedDescription)"
        }
        sharingRevision &+= 1
    }

    /// The share button's label for a project.
    func shareState(of project: Project) -> ShareState {
        _ = sharingRevision
        guard sharing.isAvailable else { return .unavailable }
        if !controller.isOwner(of: project) { return .sharedWithMe }
        return controller.isShared(project) ? .sharedByMe : .notShared
    }
}

enum ShareState {
    case unavailable, notShared, sharedByMe, sharedWithMe

    var title: String {
        switch self {
        case .unavailable, .notShared: "Share"
        case .sharedByMe: "Shared"
        case .sharedWithMe: "Shared with You"
        }
    }

    var systemImage: String {
        switch self {
        case .unavailable, .notShared: "person.crop.circle.badge.plus"
        case .sharedByMe, .sharedWithMe: "person.2.fill"
        }
    }

    var help: String {
        switch self {
        case .unavailable: "Sign in to iCloud to share projects"
        case .notShared: "Share this project with other coders"
        case .sharedByMe: "Manage who this project is shared with"
        case .sharedWithMe: "See who this project is shared with, or leave it"
        }
    }
}
