import CloudKit
import GladeCollab
import GladeStore
import SwiftUI

@main
struct GladeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.openWindow) private var openWindow
    @State private var app = AppModel()

    var body: some Scene {
        // The project list. Always shown at launch (restoring it as closed would
        // leave the app with no window), and reachable from File > Show Projects.
        Window("Projects", id: "projects") {
            ProjectListView()
                .environment(app)
                .environment(\.managedObjectContext, app.controller.viewContext)
                .task { await app.start() }
                .onAppear {
                    delegate.app = app
                    #if DEBUG
                        DebugSnapshot.openSampleIfNeeded(app: app, openWindow: openWindow)
                    #endif
                }
        }
        .defaultSize(width: 560, height: 480)
        // Window > Projects comes from GladeCommands, with its shortcut.
        .commandsRemoved()
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands { GladeCommands(app: app) }

        // One window per project.
        WindowGroup("Project", id: "workspace", for: UUID.self) { $projectID in
            if let projectID {
                ProjectWindow(projectID: projectID)
                    .environment(app)
                    .environment(\.managedObjectContext, app.controller.viewContext)
                    .task { await app.start() }
            } else {
                ContentUnavailableView(
                    "No Project", systemImage: "folder",
                    description: Text("Open a project from the Projects window."))
            }
        }
        .defaultSize(width: 1380, height: 860)
        .windowResizability(.contentMinSize)

        // One window per transcript, to work on several side by side.
        WindowGroup("Transcript", id: "transcript", for: TranscriptWindowID.self) { $id in
            if let id {
                TranscriptWindow(id: id)
                    .environment(app)
                    .environment(\.managedObjectContext, app.controller.viewContext)
                    .task { await app.start() }
            }
        }
        .defaultSize(width: 860, height: 820)

        Settings {
            DeviceModelSettingsView()
                .environment(app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var app: AppModel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            DebugSnapshot.ensureProjectsWindow()
        #endif
    }

    /// Accept an iCloud share invitation into the shared store. The inbox holds
    /// it if the invitation launched the app before AppModel was ready.
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        MainActor.assumeIsolated { ShareInbox.shared.receive(metadata) }
    }
}

/// Resolves a project ID to a workspace.
struct ProjectWindow: View {
    @Environment(AppModel.self) private var app
    let projectID: UUID
    @State private var model: WorkspaceModel?
    // Restored with the window.
    @SceneStorage("section") private var section = WorkspaceTab.transcripts.rawValue
    @SceneStorage("transcript") private var transcriptID = ""
    @SceneStorage("inspectorShown") private var inspectorShown = false
    @SceneStorage("inspectorPanel") private var inspectorPanel = InspectorTab.selection.rawValue

    var body: some View {
        Group {
            if let model {
                WorkspaceView()
                    .environment(model)
                    // Room for the sidebar, a readable transcript, and the inspector.
                    .frame(minWidth: 900, minHeight: 560)
            } else if app.coderID == nil {
                ProgressView("Loading…")
            } else {
                ContentUnavailableView(
                    "Project Not Found", systemImage: "folder.badge.questionmark",
                    description: Text("It may have been deleted on this Mac or by the project owner."))
            }
        }
        .task(id: app.coderID) {
            guard model == nil, app.coderID != nil,
                let p = app.controller.viewContext.fetchByID(Project.self, projectID)
            else { return }
            let m = WorkspaceModel(app: app, project: p)
            m.tab = WorkspaceTab(rawValue: section) ?? .transcripts
            m.showInspector = inspectorShown
            m.inspectorTab = InspectorTab(rawValue: inspectorPanel) ?? .selection
            if let id = UUID(uuidString: transcriptID), let t = p.orderedTranscripts.first(where: { $0.id == id && !$0.isDeleted }) {
                m.transcript = t
            }
            model = m
            #if DEBUG
                if let model { DebugSnapshot.run(model) }
            #endif
        }
        .navigationTitle(model?.project.name ?? "Glade")
        .onChange(of: model?.tab) { _, v in if let v { section = v.rawValue } }
        .onChange(of: model?.transcript?.id) { _, v in transcriptID = v?.uuidString ?? "" }
        .onChange(of: model?.showInspector) { _, v in if let v { inspectorShown = v } }
        .onChange(of: model?.inspectorTab) { _, v in if let v { inspectorPanel = v.rawValue } }
    }
}

// MARK: - Menu bar commands


extension FocusedValues {
    /// The workspace in the key window, for menu bar commands.
    @Entry var workspace: WorkspaceModel?
}

/// The menu bar: File, View, and Coding commands, all acting on the
/// workspace in the key window.
struct GladeCommands: Commands {
    let app: AppModel
    @FocusedValue(\.workspace) private var workspace
    @Environment(\.openWindow) private var openWindow
    @AppStorage(TranscriptPrefs.fontSizeKey) private var fontSize = TranscriptPrefs.defaultFontSize
    @AppStorage(TranscriptPrefs.popoverKey) private var showsCodingPopover = true

    @Environment(\.openURL) private var openURL

    var body: some Commands {
        SidebarCommands()
        TextEditingCommands()

        CommandGroup(after: .windowArrangement) {
            Button("Projects") { openWindow(id: "projects") }
                .keyboardShortcut("0", modifiers: [.command, .shift])
        }

        // Help: there's no help book; the guide lives with the project.
        CommandGroup(replacing: .help) {
            Button("Glade Help") { openURL(URL(string: "https://github.com/ritesh-kanchi/Glade#readme")!) }
        }

        // File
        CommandGroup(replacing: .newItem) {
            Button("New Project") {
                app.newProjectRequest &+= 1
                openWindow(id: "projects")
            }
            .keyboardShortcut("n")
            Button("Import Interview…") { workspace?.showImport = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(workspace == nil || workspace?.isSingleTranscript == true || !app.assets.isReady)
            Button("Open Transcript in New Window") {
                if let w = workspace, let t = w.transcript, let id = w.windowID(for: t) {
                    openWindow(id: "transcript", value: id)
                }
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            .disabled(workspace?.transcript == nil || workspace?.isSingleTranscript == true)
            Divider()
            Button("Project Settings…") { workspace?.showProjectSettings = true }
                .disabled(workspace == nil)
            Button("Share Project…") {
                if let w = workspace { CloudSharingPresenter.shared.present(w.project, app: app) }
            }
            .disabled(workspace == nil || !app.sharing.isAvailable)
        }

        // View
        CommandGroup(before: .sidebar) {
            ForEach(WorkspaceTab.allCases) { tab in
                Toggle(tab.rawValue, isOn: binding(tab: tab))
                    .keyboardShortcut(tab.shortcut)
                    .disabled(workspace == nil || workspace?.isSingleTranscript == true)
            }
            // An inline picker brings its own separators.
            Picker("Coders", selection: viewModeBinding) {
                Text("Individual").tag(ViewMode.individual)
                Text("All Coders").tag(ViewMode.all)
            }
            .pickerStyle(.inline)
            .disabled(workspace == nil)
        }
        CommandGroup(after: .toolbar) {
            Button("Make Text Bigger") { fontSize = TranscriptPrefs.step(fontSize, by: 1) }
                .keyboardShortcut("+")
                .disabled(fontSize >= TranscriptPrefs.fontSizes.last!)
            Button("Make Text Smaller") { fontSize = TranscriptPrefs.step(fontSize, by: -1) }
                .keyboardShortcut("-")
                .disabled(fontSize <= TranscriptPrefs.fontSizes.first!)
            Button("Actual Size") { fontSize = TranscriptPrefs.defaultFontSize }
                .keyboardShortcut("0")
                .disabled(fontSize == TranscriptPrefs.defaultFontSize)
            Divider()
        }
        CommandGroup(after: .sidebar) {
            Button(workspace?.showInspector == true ? "Hide Inspector" : "Show Inspector") {
                workspace?.showInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(workspace == nil)
            Menu("Inspector Panel") {
                ForEach(InspectorTab.allCases) { tab in
                    Toggle(tab.rawValue, isOn: binding(inspector: tab))
                        .keyboardShortcut(tab.shortcut, modifiers: [.command, .option])
                }
            }
            .disabled(workspace == nil)
        }

        // Coding
        CommandMenu("Coding") {
            Button("Apply Code…") { workspace?.requestQuickCode() }
                .keyboardShortcut("k")
                .disabled(workspace?.selection == nil)
            Button("Add Note…") { workspace?.focusInspectorField(.note) }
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
                Picker("Playback Speed", selection: Binding(get: { app.player.rate }, set: { app.player.rate = $0 })) {
                    ForEach(PlaybackBar.rates, id: \.self) { Text(PlaybackBar.rateLabel($0)).tag($0) }
                }
                .disabled(!canPlay)
                Toggle("Scroll with Recording", isOn: Binding(
                    get: { workspace?.followsPlayback ?? true },
                    set: { workspace?.followsPlayback = $0 }))
                .disabled(!canPlay)
            }
            Divider()
            Toggle("Show Coding Popover When Selecting Text", isOn: $showsCodingPopover)
            Divider()
            Button("New Code…") { workspace?.startNewCode() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(workspace == nil)
            Button("Stop Highlighting Code") { workspace?.highlightedCode = nil }
                .disabled(workspace?.highlightedCode == nil)
        }
    }

    private var canPlay: Bool {
        guard let w = workspace, let t = w.transcript, w.tab == .transcripts else { return false }
        return app.hasAudio(t)
    }

    private var isPlayingRecording: Bool {
        guard let w = workspace, let t = w.transcript else { return false }
        return w.isFollowing(t) && app.player.isTranscriptPlaying
    }

    private func binding(tab: WorkspaceTab) -> Binding<Bool> {
        Binding(
            get: { workspace?.tab == tab },
            set: { if $0 { workspace?.tab = tab } })
    }

    private func binding(inspector tab: InspectorTab) -> Binding<Bool> {
        Binding(
            get: { workspace?.showInspector == true && workspace?.inspectorTab == tab },
            set: { on in
                guard on, let workspace else { return }
                workspace.inspectorTab = tab
                workspace.showInspector = true
            })
    }

    private var viewModeBinding: Binding<ViewMode> {
        Binding(
            get: { workspace?.viewMode ?? .individual },
            set: { workspace?.viewMode = $0 })
    }
}
