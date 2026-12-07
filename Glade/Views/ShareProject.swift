import AppKit
import CloudKit
import GladeCollab
import GladeStore
import SwiftUI

/// Opens the system iCloud sharing window for a project: invite people (owner,
/// first time), manage participants or stop sharing (owner), or see the
/// participants and Remove Me (participant).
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

/// Drives `NSSharingService(named: .cloudSharing)`. Shares are invitation-only
/// with read-write participants (design: Sharing).
@MainActor
final class CloudSharingPresenter: NSObject, NSCloudSharingServiceDelegate {
    static let shared = CloudSharingPresenter()

    private weak var app: AppModel?
    private weak var window: NSWindow?
    private weak var project: Project?
    /// Kept alive while the sharing window is open.
    private var service: NSSharingService?

    func present(_ project: Project, app: AppModel) {
        let sharing = app.sharing
        guard let ck = sharing.cloudKitContainer else { return }
        let provider = NSItemProvider()
        if let share = sharing.existingShare(for: project) {
            provider.registerCloudKitShare(share, container: ck)
        } else if app.controller.isOwner(of: project) {
            let id = project.objectID
            provider.registerCloudKitShare { [weak app] completion in
                let done = UncheckedBox(completion)
                Task { @MainActor in
                    guard let app else { return done.value(nil, nil, CKError(.internalError)) }
                    do { done.value(try await app.createShare(for: id), ck, nil) } catch { done.value(nil, nil, error) }
                }
            }
        } else {
            app.reportSharingError(
                "The share for “\(project.name)” hasn’t arrived from iCloud yet. Try again in a moment.", project: project)
            return
        }
        guard let service = NSSharingService(named: .cloudSharing), service.canPerform(withItems: [provider]) else {
            app.reportSharingError("Sharing isn’t available. Check that this Mac is signed in to iCloud.", project: project)
            return
        }
        self.app = app
        self.project = project
        window = NSApp.keyWindow
        service.delegate = self
        self.service = service
        service.perform(withItems: [provider])
    }

    func sharingService(
        _ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        window ?? NSApp.keyWindow
    }

    // AppKit doesn't promise these four arrive on the main thread, so they hop
    // to the main actor themselves.

    nonisolated func options(for cloudKitSharingService: NSSharingService, share provider: NSItemProvider)
        -> NSSharingService.CloudKitOptions
    {
        [.allowPrivate, .allowReadWrite]
    }

    nonisolated func sharingService(
        _ sharingService: NSSharingService, didCompleteForItems items: [Any], error: (any Error)?
    ) {
        let message = error.flatMap { $0.isCancellation ? nil : "Sharing didn’t finish. \($0.localizedDescription)" }
        Task { @MainActor in
            if let message { self.app?.reportSharingError(message, project: self.project) }
            self.service = nil
        }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didSave share: CKShare) {
        let share = UncheckedBox(share)
        Task { @MainActor in await self.app?.shareDidSave(share.value) }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didStopSharing share: CKShare) {
        let share = UncheckedBox(share)
        Task { @MainActor in await self.app?.shareDidStop(share.value) }
    }
}

/// Carries a completion handler the sharing service gives us on one thread
/// into a main-actor task. The service accepts the call from any thread.
private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension Error {
    var isCancellation: Bool {
        let e = self as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError)
            || (e.domain == CKError.errorDomain && e.code == CKError.operationCancelled.rawValue)
    }
}
