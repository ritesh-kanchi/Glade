import GladeCollab
import GladeImport
import GladeStore
import SwiftUI

@main
struct GladeiPadApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            GladeiPadRoot()
                .environment(app)
                .environment(\.managedObjectContext, app.controller.viewContext)
                .task { await app.start() }
                #if DEBUG
                    .task { await DebugDemo.openSampleIfNeeded(app: app) }
                #endif
        }
        .commands { GladeCommands(app: app) }

        // One window per transcript, to code several side by side.
        WindowGroup("Transcript", id: TranscriptWindow.sceneID, for: TranscriptWindowID.self) { $id in
            Group {
                if let id {
                    TranscriptWindow(id: id)
                } else {
                    ContentUnavailableView(
                        "No Transcript", systemImage: "doc.text",
                        description: Text("Open a transcript from a project’s sidebar."))
                }
            }
            .environment(app)
            .environment(\.managedObjectContext, app.controller.viewContext)
            .task { await app.start() }
        }
    }
}

/// The window's root: the project grid. An open project's workspace zooms
/// out of its card and covers the grid.
struct GladeiPadRoot: View {
    var body: some View {
        ProjectListView().demoFrame()
    }
}

/// The Sharing Problem alert. It's attached to the grid and to the open
/// project's cover; `isActive` keeps only the topmost one presenting.
struct SharingErrorAlert: ViewModifier {
    @Environment(AppModel.self) private var app
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert(
            "Sharing Problem",
            isPresented: Binding(
                get: { isActive && app.sharingError != nil }, set: { if !$0 { app.sharingError = nil } })
        ) {
            Button("OK") { app.sharingError = nil }
        } message: {
            Text(app.sharingError ?? "")
        }
    }
}

extension View {
    /// `-GladeDemoCompact`: a phone-width, compact-width window, like a narrow
    /// Split View or Stage Manager window. Does nothing in release builds.
    @ViewBuilder func demoFrame() -> some View {
        #if DEBUG
            // A phone is already compact width: nothing to fake.
            if DebugDemo.compact, UIDevice.current.userInterfaceIdiom != .phone {
                environment(\.horizontalSizeClass, .compact)
                    .frame(width: 375)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.gray.opacity(0.3))
            } else {
                self
            }
        #else
            self
        #endif
    }
}

/// Resolves a project ID to a workspace model.
struct ProjectWorkspace: View {
    @Environment(AppModel.self) private var app
    @Environment(\.closeProject) private var closeProject
    let projectID: UUID
    @State private var model: WorkspaceModel?

    var body: some View {
        Group {
            if let model {
                CompactWorkspaceView().environment(model)
                    .projectTint(model.project, app: app)
                    .onDisappear { app.player.stop() }
                    // On a foldable, the fold shapes the workspace.
                    .modifier(FoldReader())
            } else if app.coderID == nil {
                ProgressView("Loading…")
            } else {
                ContentUnavailableView {
                    Label("Project Not Found", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("It may have been deleted on \(DeviceNoun.this) or by the project owner.")
                } actions: {
                    Button("Back to Projects") { closeProject() }
                }
            }
        }
        .task(id: app.coderID) {
            guard model == nil, app.coderID != nil,
                let p = app.controller.viewContext.fetchByID(Project.self, projectID)
            else { return }
            let m = WorkspaceModel(app: app, project: p)
            model = m
            #if DEBUG
                DebugDemo.run(m)
            #endif
        }
    }
}

// MARK: - Project list

struct ProjectListView: View {
    @Environment(AppModel.self) private var app
    @State private var showNew = false
    @State private var newName = ""
    @State private var renaming: Project?
    @State private var renameText = ""
    @State private var confirmDelete: Project?
    @State private var showSettings = false
    @State private var error: String?
    /// Pairs each card with the workspace that zooms out of it.
    @Namespace private var zoom
    /// This window's open project (restored with the window). Each window has
    /// its own, so two windows can show two projects.
    @SceneStorage("openProjectID") private var openProjectStorage = ""

    private var openProjectID: UUID? {
        get { UUID(uuidString: openProjectStorage) }
        nonmutating set { openProjectStorage = newValue?.uuidString ?? "" }
    }

    private var projects: [Project] {
        _ = app.changeToken
        guard let ctx = app.editContext() else { return [] }
        return ProjectService(ctx).list()
    }

    var body: some View {
        NavigationStack {
            Group {
                if app.coderID == nil {
                    ProgressView("Starting…")
                } else if projects.isEmpty {
                    ContentUnavailableView {
                        Label("No Projects", systemImage: "leaf")
                    } description: {
                        Text("Create a project or open the synthetic sample.")
                    } actions: {
                        Button("New Project") { showNew = true }.buttonStyle(.borderedProminent)
                        Button("Open Sample Project") { loadSample() }.buttonStyle(.bordered)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(
                            // Compact width at accessibility sizes: one column
                            // that fits the screen (a 400 pt minimum wouldn't).
                            columns: sizeClass == .compact && typeSize.isAccessibilitySize
                                ? [GridItem(.flexible())]
                                : [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 400 : 280), spacing: 20)],
                            spacing: 20
                        ) {
                            ForEach(projects, id: \.objectID) { card($0) }
                        }
                        assetStatus
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 24)
                    }
                    .contentMargins(20, for: .scrollContent)
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("Projects")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Glade Settings", systemImage: "gearshape")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if sizeClass == .compact {
                        // One + on a phone: New Project, or the sample from its menu.
                        Menu {
                            Button("New Project", systemImage: "plus") {
                                newName = ""
                                showNew = true
                            }
                            Button("Open Sample Project", systemImage: "leaf", action: loadSample)
                        } label: {
                            Label("New Project", systemImage: "plus")
                        } primaryAction: {
                            newName = ""
                            showNew = true
                        }
                        .disabled(app.coderID == nil)
                    } else {
                        Button("Open Sample Project", action: loadSample).disabled(app.coderID == nil)
                        Button {
                            newName = ""
                            showNew = true
                        } label: {
                            Label("New Project", systemImage: "plus")
                        }
                        .disabled(app.coderID == nil)
                    }
                }
            }
        }
        // File > New Project acts on this window only (each window keeps its
        // own open project).
        .focusedSceneValue(\.newProject, NewProjectAction {
            openProjectID = nil
            newName = ""
            showNew = true
        })
        .alert("New Project", isPresented: $showNew) {
            TextField("Project name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: create)
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .alert("Rename Project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let p = renaming, let ctx = app.editContext() {
                    do { try ProjectService(ctx).rename(p, to: renameText) } catch { self.error = error.localizedDescription }
                }
                renaming = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .alert(
            error == nil && app.startupError != nil ? "Glade Couldn’t Open Its Data" : "The Action Couldn’t Be Completed",
            isPresented: Binding(
                get: { error != nil || (app.startupError != nil && !startupErrorShown) },
                set: { if !$0 { error = nil; startupErrorShown = true } })
        ) {
            Button("OK") {
                if error != nil { error = nil } else { startupErrorShown = true }
            }
        } message: {
            Text(error ?? app.startupError ?? "")
        }
        // Over the grid, Glade Settings presents from here; over an open
        // project, from the workspace cover (the grid is already presenting it).
        .modifier(GladeSettingsSheet(isPresented: Binding(
            get: { showSettings && openProjectID == nil }, set: { showSettings = $0 })))
        .modifier(SharingErrorAlert(isActive: openProjectID == nil))
        .fullScreenCover(item: openProject) { open in
            ProjectWorkspace(projectID: open.id)
                .id(open.id)
                .environment(\.closeProject, CloseProjectAction { openProjectID = nil })
                .modifier(GladeSettingsSheet(isPresented: $showSettings))
                .modifier(SharingErrorAlert(isActive: true))
                .navigationTransition(.zoom(sourceID: open.id as UUID?, in: zoom))
                // A downward swipe at the top of a transcript shouldn't close the project.
                .interactiveDismissDisabled()
                .demoFrame()
        }
        .focusedSceneValue(\.gladeSettings, $showSettings)
        .focusedSceneValue(\.openProject, Binding(get: { openProjectID }, set: { openProjectID = $0 }))
        // The debug demo (or another request) opens a project here.
        .onChange(of: app.openProjectRequest, initial: true) { _, id in
            guard let id else { return }
            app.openProjectRequest = nil
            openProjectID = id
        }
        #if DEBUG
            // `-GladeDemoSettings`: open Glade Settings at launch, for screenshots.
            .onAppear { if ProcessInfo.processInfo.arguments.contains("-GladeDemoSettings") { showSettings = true } }
        #endif
    }

    /// The open project, for the cover. Closing it (Projects, ⇧⌘0) clears `openProjectID`.
    private struct OpenProject: Identifiable { let id: UUID }

    private var openProject: Binding<OpenProject?> {
        Binding(get: { openProjectID.map(OpenProject.init) }, set: { openProjectID = $0?.id })
    }

    @ViewBuilder private var assetStatus: some View {
        switch app.assets.state {
        // Shown only while files download or after a failure; nothing when ready.
        case .checking, .ready: EmptyView()
        case .downloading: Label(AssetInstaller.notice, systemImage: "arrow.down.circle")
        case .failed(let why): CautionLabel(why)
        }
    }

    @State private var startupErrorShown = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    private func card(_ project: Project) -> some View {
        let shape = RoundedRectangle(cornerRadius: ProjectCard.cornerRadius)
        return Button {
            open(project)
        } label: {
            ProjectCard(project: project, shareState: app.shareState(of: project))
        }
        .buttonStyle(CardButtonStyle())
        .matchedTransitionSource(id: project.id, in: zoom) { $0.clipShape(shape) }
        .contentShape(.contextMenuPreview, shape)
        .contentShape(.hoverEffect, shape)
        .hoverEffect(.lift)
        .accessibilityHint("Opens the project")
        .accessibilityAction(named: "Rename") { startRename(project) }
        .accessibilityAction(named: canDelete(project) ? "Delete" : "Leave Project") {
            if canDelete(project) { confirmDelete = project } else { CloudSharingPresenter.shared.present(project, app: app) }
        }
        .contextMenu {
            Button("Open", systemImage: "folder") { open(project) }
            Button("Rename", systemImage: "pencil") { startRename(project) }
            if app.sharing.isAvailable {
                Button(
                    app.shareState(of: project) == .notShared ? "Share…" : "Manage Sharing…",
                    systemImage: "person.crop.circle.badge.plus"
                ) { CloudSharingPresenter.shared.present(project, app: app) }
            }
            AccentMenu(current: project.accent) { setAccent($0, of: project) }
            Divider()
            if canDelete(project) {
                Button("Delete…", systemImage: "trash", role: .destructive) { confirmDelete = project }
            } else {
                // Remove Me lives in the iCloud sharing screen.
                Button("Leave Project…", systemImage: "rectangle.portrait.and.arrow.right") {
                    CloudSharingPresenter.shared.present(project, app: app)
                }
            }
        }
        // On the card, so the iPad popover points at it.
        .confirmationDialog(
            "Delete “\(project.name)”?",
            isPresented: Binding(get: { confirmDelete == project }, set: { if !$0 { confirmDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Project", role: .destructive) {
                if let ctx = app.editContext() {
                    do { try ProjectService(ctx).delete(project) } catch { self.error = error.localizedDescription }
                }
                confirmDelete = nil
            }
        } message: {
            Text("This removes its transcripts, codings, notes, and the original text and placeholder lists on \(DeviceNoun.this). You can’t undo this.")
        }
    }

    private func startRename(_ project: Project) {
        renameText = project.name
        renaming = project
    }

    private func canDelete(_ p: Project) -> Bool {
        guard let ctx = app.editContext() else { return false }
        return ProjectService(ctx).canDelete(p)
    }

    private func setAccent(_ accent: ProjectAccent, of project: Project) {
        guard let ctx = app.editContext() else { return }
        do { try ProjectService(ctx).setAccent(accent, of: project) } catch { self.error = error.localizedDescription }
    }

    private func create() {
        guard let ctx = app.editContext(), !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            let p = try ProjectService(ctx).create(name: newName)
            newName = ""
            open(p)
        } catch { self.error = error.localizedDescription }
    }

    private func loadSample() {
        do { open(try app.loadSampleProject()) } catch { self.error = error.localizedDescription }
    }

    private func open(_ p: Project) { openProjectID = p.id }
}

/// Closes the project open in this window and returns to its project grid.
struct CloseProjectAction {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @MainActor func callAsFunction() { action() }
}

extension EnvironmentValues {
    @Entry var closeProject = CloseProjectAction {}
}

extension FocusedValues {
    /// The focused window's open project (File > Show Projects clears it).
    @Entry var openProject: Binding<UUID?>?
    /// Asks the focused window's project grid for a new project's name.
    @Entry var newProject: NewProjectAction?
}

/// File > New Project for one window: back to its grid, and ask for a name.
struct NewProjectAction {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @MainActor func callAsFunction() { action() }
}

// MARK: - Hardware keyboard commands

extension FocusedValues {
    /// The workspace in the focused scene, for menu bar and ⌘-hold commands.
    @Entry var workspace: WorkspaceModel?
}

/// File, View, and Coding commands, mirroring the Mac app. iPadOS shows them
/// in the menu bar and in the ⌘-hold shortcut overlay.
struct GladeCommands: Commands {
    let app: AppModel
    @FocusedValue(\.workspace) private var workspace
    @FocusedValue(\.gladeSettings) private var gladeSettings
    @FocusedValue(\.openProject) private var openProject
    @FocusedValue(\.newProject) private var newProject
    @Environment(\.openWindow) private var openWindow
    @AppStorage(TranscriptPrefs.textScaleKey) private var textScale = TranscriptPrefs.defaultScale

    var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { gladeSettings?.wrappedValue = true }
                .keyboardShortcut(",")
                .disabled(gladeSettings == nil)
        }

        // File
        CommandGroup(after: .newItem) {
            Button("New Project") { newProject?() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(app.coderID == nil || newProject == nil)
            Button("Import Interview…") { workspace?.showImport = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(workspace == nil || workspace?.isSingleTranscript == true || !app.assets.isReady)
            Button("Open Transcript in New Window") {
                if let w = workspace, let t = w.transcript, let id = w.windowID(for: t) {
                    openWindow(id: TranscriptWindow.sceneID, value: id)
                }
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            .disabled(workspace?.transcript == nil || workspace?.isSingleTranscript == true)
            Button("Show Projects") { openProject?.wrappedValue = nil }
                .keyboardShortcut("0", modifiers: [.command, .shift])
                .disabled(openProject?.wrappedValue == nil)
            Button("Project Settings…") { workspace?.showProjectSettings = true }
                .disabled(workspace == nil)
        }

        // View
        CommandGroup(before: .sidebar) {
            Button("Transcripts") { workspace?.showTranscriptList() }
                .keyboardShortcut("1")
                .disabled(workspace == nil || workspace?.isSingleTranscript == true)
            ForEach(SidebarPanel.allCases) { panel in
                Button(panel.rawValue) { workspace?.open(panel) }
                    .keyboardShortcut(panel.shortcut)
                    .disabled(workspace == nil || workspace?.isSingleTranscript == true)
            }
            Picker("Coders", selection: viewModeBinding) {
                Text("Individual").tag(ViewMode.individual)
                Text("All Coders").tag(ViewMode.all)
            }
            .pickerStyle(.inline)
            .disabled(workspace == nil)
            Button(workspace?.showInspector == true ? "Hide Inspector" : "Show Inspector") {
                workspace?.showInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(workspace == nil)
            Menu("Inspector Panel") {
                ForEach(InspectorTab.allCases) { tab in
                    Button(tab.rawValue) { workspace?.open(tab) }
                        .keyboardShortcut(tab.shortcut)
                }
            }
            .disabled(workspace == nil)
            Divider()
            Button("Make Text Bigger") { textScale = TranscriptPrefs.step(textScale, by: 1) }
                .keyboardShortcut("+")
                .disabled(textScale >= TranscriptPrefs.scales.last!)
            Button("Make Text Smaller") { textScale = TranscriptPrefs.step(textScale, by: -1) }
                .keyboardShortcut("-")
                .disabled(textScale <= TranscriptPrefs.scales.first!)
            Button("Default Text Size") { textScale = TranscriptPrefs.defaultScale }
                .keyboardShortcut("0")
                .disabled(textScale == TranscriptPrefs.defaultScale)
        }

        // Coding
        CommandMenu("Coding") {
            Button("Apply Code…") { workspace?.requestQuickCode() }
                .keyboardShortcut("k")
                .disabled(workspace?.selection == nil)
            Button("Add Note…") { workspace?.focusInspector(note: true) }
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(workspace?.selection == nil)
            Button("Edit Turn Text…") { workspace?.editingTurn = workspace?.selection?.turn }
                .disabled(workspace?.selection == nil)
            Divider()
            Section("Recording") {
                Button(isPlayingRecording ? "Pause Recording" : "Play Recording") {
                    if let w = workspace, let t = w.transcript { w.togglePlayback(t) }
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(!canPlay)
                Button("Skip Back 10 Seconds") {
                    if let w = workspace, let t = w.transcript { w.skip(t, by: -10) }
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!canPlay)
                Button("Skip Forward 10 Seconds") {
                    if let w = workspace, let t = w.transcript { w.skip(t, by: 10) }
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!canPlay)
                Toggle("Scroll with Recording", isOn: Binding(
                    get: { workspace?.followsPlayback ?? true },
                    set: { workspace?.followsPlayback = $0 }))
                .disabled(!canPlay)
            }
            Divider()
            Button("New Code…") { workspace?.showNewCode = true }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(workspace == nil)
            Button("Stop Highlighting Code") { workspace?.highlightedCode = nil }
                .disabled(workspace?.highlightedCode == nil)
        }
    }

    private var canPlay: Bool {
        guard let w = workspace, let t = w.transcript, !t.isDeleted else { return false }
        return app.hasAudio(t)
    }

    private var isPlayingRecording: Bool {
        guard let w = workspace, let t = w.transcript else { return false }
        return w.isFollowing(t) && app.player.isTranscriptPlaying
    }

    private var viewModeBinding: Binding<ViewMode> {
        Binding(get: { workspace?.viewMode ?? .individual }, set: { workspace?.viewMode = $0 })
    }
}
