import CloudKit
import GladeCollab
import GladeStore
import SwiftUI
import UIKit

/// Shares a project over iCloud: the share sheet to invite people the first
/// time, then the iCloud sharing screen to manage participants or stop
/// sharing (owner), or to see participants and Remove Me (participant).
struct ShareProjectButton: View {
    @Environment(AppModel.self) private var app
    let project: Project

    var body: some View {
        _ = app.changeToken
        let state = app.shareState(of: project)
        return Button {
            CloudSharingPresenter.shared.present(project, app: app)
        } label: {
            Label(state.title, systemImage: state.systemImage)
        }
        .help(state.help)
        .disabled(state == .unavailable)
    }
}

/// Presents the system sharing UI from the frontmost view controller. Shares
/// are invitation-only with read-write participants (design: Sharing).
@MainActor
final class CloudSharingPresenter: NSObject, UICloudSharingControllerDelegate {
    static let shared = CloudSharingPresenter()

    private weak var app: AppModel?
    private var projectName = ""

    func present(_ project: Project, app: AppModel) {
        let sharing = app.sharing
        guard let ck = sharing.cloudKitContainer, let host = Self.frontmostViewController() else { return }
        self.app = app
        projectName = project.name

        if let share = sharing.existingShare(for: project) {
            let controller = UICloudSharingController(share: share, container: ck)
            controller.availablePermissions = [.allowPrivate, .allowReadWrite]
            controller.delegate = self
            controller.modalPresentationStyle = .formSheet
            host.present(controller, animated: true)
            return
        }
        guard app.controller.isOwner(of: project) else {
            app.sharingError = "The share for “\(project.name)” hasn’t arrived from iCloud yet. Try again in a moment."
            return
        }

        // First share: the system share sheet (Messages, Mail, Copy Link)
        // creates the share when the person picks how to invite.
        let id = project.objectID
        let provider = NSItemProvider()
        let options = CKAllowedSharingOptions(
            allowedParticipantPermissionOptions: .readWrite,
            allowedParticipantAccessOptions: .specifiedRecipientsOnly)
        provider.registerCKShare(container: ck, allowedSharingOptions: options) { [weak app] in
            guard let app else { throw CKError(.internalError) }
            return try await app.createShare(for: id)
        }
        let name = project.name
        let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
        configuration.metadataProvider = { key in key == .title ? name : nil }
        let sheet = UIActivityViewController(activityItemsConfiguration: configuration)
        if let popover = sheet.popoverPresentationController {
            // Anchored at the top trailing corner, where the Share button sits.
            let view = host.view!
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.maxX - 80, y: view.safeAreaInsets.top, width: 1, height: 1)
            popover.permittedArrowDirections = .up
        }
        sheet.completionWithItemsHandler = { [weak app] _, _, _, error in
            if let error, !error.isCancellation {
                app?.sharingError = "Sharing didn’t finish. \(error.localizedDescription)"
            }
        }
        host.present(sheet, animated: true)
    }

    private static func frontmostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    // MARK: UICloudSharingControllerDelegate

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
        guard !error.isCancellation else { return }
        app?.sharingError = "Sharing didn’t finish. \(error.localizedDescription)"
    }

    func itemTitle(for csc: UICloudSharingController) -> String? { projectName }

    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
        guard let app, let share = csc.share else { return }
        Task { await app.shareDidSave(share) }
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        guard let app, let share = csc.share else { return }
        Task { await app.shareDidStop(share) }
    }
}

extension Error {
    var isCancellation: Bool {
        let e = self as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError)
            || (e.domain == CKError.errorDomain && e.code == CKError.operationCancelled.rawValue)
    }
}

// MARK: - Receiving invitations

/// Gives every scene a delegate that receives iCloud share invitations; the
/// SwiftUI app has no other hook for them.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// An invitation that launched the app arrives with the scene.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let metadata = options.cloudKitShareMetadata { ShareInbox.shared.receive(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        ShareInbox.shared.receive(metadata)
    }
}
