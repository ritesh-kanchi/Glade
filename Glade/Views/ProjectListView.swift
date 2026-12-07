import CoreData
import GladeCollab
import GladeImport
import GladeStore
import SwiftUI

struct ProjectListView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    /// A project just made with New Project: naming it opens it.
    @State private var openAfterRename: NSManagedObjectID?
    @State private var renaming: Project?
    @State private var renameText = ""
    @State private var confirmDelete: Project?
    @State private var error: String?
    @State private var selected: NSManagedObjectID?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case rename }

    private var projects: [Project] {
        _ = app.changeToken
        guard let ctx = app.editContext() else { return [] }
        return ProjectService(ctx).list()
    }

    var body: some View {
        Group {
            if app.coderID == nil {
                ProgressView("Starting…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if projects.isEmpty {
                ContentUnavailableView {
                    Label("No Projects", systemImage: "leaf")
                } description: {
                    Text("Create a project with the + button, or open the synthetic sample.")
                } actions: {
                    Button("Open Sample Project") { loadSample() }
                }
                .frame(maxHeight: .infinity)
            } else {
                List(selection: $selected) {
                    ForEach(projects, id: \.objectID) { project in
                        row(project).tag(project.objectID)
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: NSManagedObjectID.self) { ids in
                    if let p = project(ids.first) {
                        Button("Open") { open(p) }
                        Button("Rename") { startRename(p) }
                        if app.sharing.isAvailable {
                            Button(app.shareState(of: p) == .notShared ? "Share…" : "Manage Sharing…") {
                                CloudSharingPresenter.shared.present(p, app: app)
                            }
                        }
                        Divider()
                        if canDelete(p) {
                            Button("Delete…", role: .destructive) { confirmDelete = p }
                        } else {
                            // Remove Me lives in the sharing window.
                            Button("Leave Project…") { CloudSharingPresenter.shared.present(p, app: app) }
                        }
                    }
                } primaryAction: { ids in
                    if let p = project(ids.first) { open(p) }
                }
                .onDeleteCommand {
                    if let p = project(selected), canDelete(p) { confirmDelete = p }
                }
            }
        }
        .frame(minWidth: 480, minHeight: 380)
        .navigationSubtitle(assetSubtitle)
        .toolbar {
            // Shown only while language files download (not for a quick check).
            if case .downloading = app.assets.state {
                ToolbarItem { ProgressView().controlSize(.small).accessibilityLabel(AssetInstaller.notice) }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("New Project", systemImage: "plus", action: createUntitled)
                    .help("Create a project and name it (⌘N)")
                    .disabled(app.coderID == nil)
            }
            if !projects.isEmpty {
                ToolbarItem {
                    Button("Open Sample Project", systemImage: "leaf", action: loadSample)
                        .help("Load a synthetic project with three interviews and two coders")
                        .disabled(app.coderID == nil)
                }
            }
        }
        .alert(
            error == nil && app.startupError != nil ? "Glade Couldn’t Open Its Data" : "The Action Couldn’t Be Completed",
            isPresented: Binding(get: { error != nil || (app.startupError != nil && !startupErrorShown) },
                                 set: { if !$0 { error = nil; startupErrorShown = true } })
        ) {
            Button("OK") {
                if error != nil { error = nil } else { startupErrorShown = true }
            }
        } message: {
            Text(error ?? app.startupError ?? "")
        }
        .confirmationDialog(
            "Delete “\(confirmDelete?.name ?? "")”?",
            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Project", role: .destructive) {
                if let p = confirmDelete, let ctx = app.editContext() {
                    do { try ProjectService(ctx).delete(p) } catch { self.error = error.localizedDescription }
                }
                confirmDelete = nil
            }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("This removes its transcripts, codings, notes, and the original text and placeholder lists on this Mac. You can’t undo this.")
        }
        .alert(
            "Sharing Problem",
            // Errors from a project's Share button show in that project's window.
            isPresented: Binding(
                get: { app.sharingError != nil && app.sharingErrorProject == nil },
                set: { if !$0 { app.clearSharingError() } })
        ) {
            Button("OK") { app.clearSharingError() }
        } message: {
            Text(app.sharingError ?? "")
        }
        .onChange(of: app.newProjectRequest, initial: true) { _, request in
            guard request > app.handledNewProjectRequest, app.coderID != nil else { return }
            app.handledNewProjectRequest = request
            createUntitled()
        }
    }

    @State private var startupErrorShown = false

    private func canDelete(_ p: Project) -> Bool {
        guard let ctx = app.editContext() else { return false }
        return ProjectService(ctx).canDelete(p)
    }

    private func project(_ id: NSManagedObjectID?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.objectID == id }
    }

    private func startRename(_ p: Project) {
        renameText = p.name
        renaming = p
        focus = .rename
    }

    private func commitRename(_ project: Project) {
        let name = renameText.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, name != project.name, let ctx = app.editContext() {
            do { try ProjectService(ctx).rename(project, to: name) } catch { self.error = error.localizedDescription }
        }
        renaming = nil
        if openAfterRename == project.objectID {
            openAfterRename = nil
            open(project)
        }
    }

    /// The on-device language files' state, as the window subtitle.
    private var assetSubtitle: String {
        switch app.assets.state {
        // Only while files download or after a failure; nothing when ready.
        case .checking, .ready: ""
        case .downloading: AssetInstaller.notice
        case .failed(let why): why
        }
    }

    private func row(_ project: Project) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if renaming == project {
                    TextField("Project Name", text: $renameText)
                        .focused($focus, equals: .rename)
                        .onSubmit { commitRename(project) }
                        .onExitCommand { renaming = nil }
                } else {
                    Text(project.name).font(.headline)
                }
                Text(summary(project)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if case let state = app.shareState(of: project), state == .sharedByMe || state == .sharedWithMe {
                Label(state.title, systemImage: state.systemImage)
                    .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
            }
            if project.modelPolicy != .onDeviceOnly {
                Label(policyLabel(project.modelPolicy), systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                    .help("Model policy: what may leave this Mac for an outside model")
            }
        }
        .padding(.vertical, 4)
        .help("Double-click to open \(project.name)")
    }

    private func summary(_ p: Project) -> String {
        let codings = p.codes.reduce(0) { $0 + $1.codings.count }
        return "\(p.transcripts.count) transcripts · \(p.activeCodes.count) codes · \(codings) codings"
    }

    private func policyLabel(_ p: ModelPolicy) -> String {
        switch p {
        case .onDeviceOnly: "On-device only"
        case .codebookOnly: "Codebook only"
        case .outsideModelAllowed: "Outside model allowed"
        }
    }

    /// New Project (+ or ⌘N): creates "Untitled Project", selects it, and
    /// starts renaming it in place, as Finder does with New Folder. Return
    /// names it and opens it.
    private func createUntitled() {
        guard let ctx = app.editContext() else { return }
        let names = Set(projects.map(\.name))
        var name = "Untitled Project"
        var n = 2
        while names.contains(name) {
            name = "Untitled Project \(n)"
            n += 1
        }
        do {
            let p = try ProjectService(ctx).create(name: name)
            selected = p.objectID
            openAfterRename = p.objectID
            startRename(p)
        } catch { self.error = error.localizedDescription }
    }

    private func loadSample() {
        do { open(try app.loadSampleProject()) } catch { self.error = error.localizedDescription }
    }

    private func open(_ p: Project) {
        if let id = p.id { openWindow(id: "workspace", value: id) }
    }
}
