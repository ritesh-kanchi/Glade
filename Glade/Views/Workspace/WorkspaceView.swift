import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

/// G1: one window with the codebook, the transcript, and the review, notes,
/// disagreement, and notice panels.
///
/// The sidebar starts with a section switcher (Transcripts, Codebook, Filter),
/// like the navigator switcher in Xcode: each section replaces both the
/// sidebar list and the detail. Project-level controls (Project Settings, and
/// Import or New Code in each section's bottom bar) live in the sidebar; the
/// window toolbar keeps view controls (Individual / All, Inspector).
/// View > Transcripts / Codebook / Filter (⌘1–⌘3) switches from the keyboard.
struct WorkspaceView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            VStack(spacing: 0) {
                SectionSwitcher(selection: $model.tab)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                switch model.tab {
                case .transcripts: TranscriptListSidebar()
                case .codebook: CodeListSidebar()
                case .filter: FilterSidebar()
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 400)
            .toolbar {
                ToolbarItem {
                    Button {
                        model.showProjectSettings = true
                    } label: {
                        Label("Project Settings", systemImage: "gearshape")
                    }
                    .help("Project name and model policy")
                }
                ToolbarItem {
                    ShareProjectButton(project: model.project)
                }
            }
        } detail: {
            Group {
                switch model.tab {
                case .transcripts: detail
                case .codebook: CodebookDetail()
                case .filter: FilterResultsView()
                }
            }
            // On the detail column, so these sit over the content and the
            // sidebar's own toolbar area keeps Project Settings and Share.
            .toolbar(id: "workspace") { WorkspaceToolbar() }
        }
        .navigationSubtitle(subtitle)
        .modifier(WorkspaceChrome())
    }

    private var subtitle: String {
        switch model.tab {
        case .transcripts: model.transcript.map { $0.isDeleted ? "" : TranscriptStats.line($0, model: model) } ?? ""
        case .codebook:
            "\(model.project.activeCodes.count) code\(model.project.activeCodes.count == 1 ? "" : "s")"
        case .filter:
            model.filterCodes.isEmpty
                ? "No codes chosen"
                : "\(model.filterCodes.count) code\(model.filterCodes.count == 1 ? "" : "s") · \(model.filterMatch == .all ? "all must overlap" : "any")"
        }
    }

    @ViewBuilder private var detail: some View {
        if let t = model.transcript, !t.isDeleted {
            TranscriptDetail(transcript: t)
        } else {
            ContentUnavailableView {
                Label("No Transcripts", systemImage: "doc.text")
            } description: {
                Text("Import a recording or a plain-text interview, or drop one here. Glade flags possible identifiers on this Mac before anything is shared.")
            } actions: {
                Button("Import Interview…") { model.showImport = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!app.assets.isReady)
                    .help(app.assets.isReady ? "Import a recording or a text transcript (⇧⌘I)" : ImportHelp.assetsPending)
                if !app.assets.isReady {
                    // Why Import is disabled, and that it's temporary.
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Downloading on-device language files…").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                if let url = urls.first { model.importDropped(url) }
            }
        }
    }
}

/// The transcript with its playback bar (when this Mac has the recording).
struct TranscriptDetail: View {
    @Environment(WorkspaceModel.self) private var model
    let transcript: Transcript

    var body: some View {
        TranscriptView(transcript: transcript)
            .overlay(alignment: .bottom) {
                if model.app.hasAudio(transcript) {
                    PlaybackBar(transcript: transcript)
                }
            }
    }
}

/// The window subtitle for a transcript: its name and counts.
enum TranscriptStats {
    @MainActor static func line(_ t: Transcript, model: WorkspaceModel, includeTitle: Bool = true) -> String {
        _ = model.app.changeToken
        let turns = t.turns
        let codings = turns.flatMap(\.codings).filter { !$0.isDeleted && model.isVisible($0) }.count
        let counts = "\(turns.count) turns · \(codings) coding\(codings == 1 ? "" : "s")"
        return includeTitle ? "\(t.title) — \(counts)" : counts
    }
}

/// Toolbar items shared by project and transcript windows. Customizable
/// (View > Customize Toolbar), so each item keeps a stable ID and label.
struct WorkspaceToolbar: CustomizableToolbarContent {
    @Environment(WorkspaceModel.self) private var model

    var body: some CustomizableToolbarContent {
        // Always a labeled item, so View > Customize Toolbar can show it.
        ToolbarItem(id: "highlight") {
            if let code = model.highlightedCode {
                Button {
                    model.highlightedCode = nil
                } label: {
                    Label {
                        Text(code.name).lineLimit(1)
                    } icon: {
                        HStack(spacing: 6) {
                            CodeSwatch(code: code, size: 9)
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                    .labelStyle(.titleAndIcon)
                }
                .help("Highlighting \(code.name). Click to stop.")
                .accessibilityLabel("Stop highlighting \(code.name)")
            } else {
                Button {} label: { Label("Highlight", systemImage: "highlighter") }
                    .disabled(true)
                    .help("Choose Show in Transcript on a code to highlight it here")
            }
        }
        ToolbarItem(id: "coders") {
            Picker("Coders", selection: Binding(get: { model.viewMode }, set: { model.viewMode = $0 })) {
                Label("Individual", systemImage: "person")
                    .help("Individual: only your codings and notes")
                    .tag(ViewMode.individual)
                Label("All Coders", systemImage: "person.2")
                    .help("All Coders: every coder’s codings and notes")
                    .tag(ViewMode.all)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help(model.viewMode == .all ? "Showing every coder’s codings (All Coders)" : "Showing only your codings (Individual)")
        }
        ToolbarItem(id: "inspector") {
            let waiting = model.attentionCount
            Button {
                model.showInspector.toggle()
            } label: {
                // No badge API for Mac toolbar items: the count sits beside the
                // symbol while the inspector is hidden.
                if waiting > 0, !model.showInspector {
                    // A Label, so Icon and Text mode keeps the title.
                    Label {
                        Text("Inspector")
                    } icon: {
                        HStack(spacing: 4) {
                            Image(systemName: "sidebar.trailing")
                            Text(waiting > 99 ? "99+" : "\(waiting)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                    }
                } else {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
            }
            .help((model.showInspector ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
                + (waiting > 0 ? " — \(waiting) waiting in Review and Notices" : ""))
            .accessibilityLabel("Inspector")
            .accessibilityValue(waiting > 0 ? "\(waiting) waiting" : "")
        }
    }
}

/// The inspector, sheets, alerts, and menu bar hookup every workspace window has.
struct WorkspaceChrome: ViewModifier {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.undoManager) private var undoManager

    private var removalOwner: String { model.displayName(model.pendingRemoval?.coderID ?? "") }
    private var removalTitle: String {
        "Remove \(removalOwner)’s “\(model.pendingRemoval?.code?.name ?? "")” Coding?"
    }

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .inspector(isPresented: $model.showInspector) {
                InspectorPanel()
                    .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
            }
            .focusedSceneValue(\.workspace, model)
            .onAppear { model.undoManager = undoManager }
            .onChange(of: undoManager) { _, um in model.undoManager = um }
            .onDisappear { model.detachUndo() }
            .alert(
                removalTitle,
                isPresented: Binding(get: { model.pendingRemoval != nil }, set: { if !$0 { model.pendingRemoval = nil } })
            ) {
                Button("Remove Coding", role: .destructive) { model.confirmPendingRemoval() }
                Button("Cancel", role: .cancel) { model.pendingRemoval = nil }
            } message: {
                Text("\(removalOwner) will see that you removed it.")
            }
            .alert(
                "Replace Codes for \(model.pendingResolve?.coderNames.count ?? 2) Coders?",
                isPresented: Binding(get: { model.pendingResolve != nil }, set: { if !$0 { model.pendingResolve = nil } })
            ) {
                Button("Resolve") { model.confirmPendingResolve() }
                Button("Cancel", role: .cancel) { model.pendingResolve = nil }
            } message: {
                Text(
                    "\(ListFormatter.localizedString(byJoining: model.pendingResolve?.coderNames ?? [])) will each have only the agreed codes on this text."
                )
            }
            .sheet(isPresented: $model.showImport) { ImportFlowView().environment(model).environment(app) }
            .sheet(isPresented: $model.showProjectSettings) { ProjectSettingsView().environment(model).environment(app) }
            .sheet(item: $model.editingTurn) { turn in TurnEditSheet(turn: turn).environment(model) }
            .sheet(isPresented: $model.showNewCode) { NewCodeForm().environment(model) }
            .alert(
                model.errorTitle ?? "Couldn’t Complete the Action",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { if !$0 { model.errorMessage = nil; model.errorTitle = nil } })
            ) {
                Button("OK") { model.errorMessage = nil; model.errorTitle = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            // A Share started from this window that failed.
            .alert(
                "Couldn’t Share “\(app.sharingErrorProject?.name ?? "")”",
                isPresented: Binding(
                    get: {
                        app.sharingError != nil && !model.isSingleTranscript
                            && app.sharingErrorProject?.id == model.project.id
                    },
                    set: { if !$0 { app.clearSharingError() } })
            ) {
                Button("OK") { app.clearSharingError() }
            } message: {
                Text(app.sharingError ?? "")
            }
            .confirmationDialog(
                "Delete “\(model.confirmingTranscriptDeletion?.title ?? "")”?",
                isPresented: Binding(
                    get: { model.confirmingTranscriptDeletion != nil },
                    set: { if !$0 { model.confirmingTranscriptDeletion = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete Transcript", role: .destructive) {
                    if let t = model.confirmingTranscriptDeletion { model.deleteTranscript(t) }
                    model.confirmingTranscriptDeletion = nil
                }
                Button("Cancel", role: .cancel) { model.confirmingTranscriptDeletion = nil }
            } message: {
                Text("This removes the transcript and every coder’s codings and notes on it, for all collaborators. You can’t undo this.")
            }
    }
}

/// A window with one transcript, opened from the sidebar (double-click or
/// Open in New Window) so several interviews can be coded side by side.
/// It has its own selection and inspector; edits show up in every window.
struct TranscriptWindow: View {
    @Environment(AppModel.self) private var app
    let id: TranscriptWindowID
    @State private var model: WorkspaceModel?
    @SceneStorage("inspectorShown") private var inspectorShown = false
    @SceneStorage("inspectorPanel") private var inspectorPanel = InspectorTab.selection.rawValue

    var body: some View {
        Group {
            if let model {
                TranscriptWindowContent().environment(model)
            } else if app.coderID == nil {
                ProgressView("Loading…")
            } else {
                ContentUnavailableView(
                    "Transcript Not Found", systemImage: "doc.questionmark",
                    description: Text("It may have been deleted on this Mac or by a collaborator."))
            }
        }
        .task(id: app.coderID) {
            guard model == nil, app.coderID != nil else { return }
            let moc = app.controller.viewContext
            guard let p = moc.fetchByID(Project.self, id.project), let t = moc.fetchByID(Transcript.self, id.transcript)
            else { return }
            let m = WorkspaceModel(app: app, project: p, transcript: t)
            m.showInspector = inspectorShown
            m.inspectorTab = InspectorTab(rawValue: inspectorPanel) ?? .selection
            model = m
        }
        .onChange(of: model?.showInspector) { _, v in if let v { inspectorShown = v } }
        .onChange(of: model?.inspectorTab) { _, v in if let v { inspectorPanel = v.rawValue } }
    }
}

struct TranscriptWindowContent: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        Group {
            if let t = model.transcript, !t.isDeleted {
                TranscriptDetail(transcript: t)
                    .navigationTitle(t.title)
                    .navigationSubtitle("\(model.project.name) — " + TranscriptStats.line(t, model: model, includeTitle: false))
            } else {
                ContentUnavailableView(
                    "Transcript Deleted", systemImage: "doc.questionmark",
                    description: Text("This transcript was removed from the project."))
            }
        }
        .frame(minWidth: 520, minHeight: 400)
        .toolbar(id: "transcript-window") { WorkspaceToolbar() }
        .modifier(WorkspaceChrome())
    }
}

/// The sidebar's section switcher: a segmented control with symbol and title.
struct SectionSwitcher: View {
    @Binding var selection: WorkspaceTab

    var body: some View {
        Picker("Section", selection: $selection) {
            ForEach(WorkspaceTab.allCases) { tab in
                Label(tab.rawValue, systemImage: tab.symbol)
                    .labelStyle(.titleOnly)
                    .help("\(tab.rawValue) (⌘\(String(tab.shortcut.character)))")
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .frame(maxWidth: .infinity)
    }
}

/// The strip at the bottom of a sidebar with an add button and a status
/// line, like the + bar in Notes or Xcode.
/// Why Import is unavailable while the on-device language files download.
enum ImportHelp {
    static let assetsPending =
        "Glade is downloading on-device language files. Import is available when they finish."
}

struct SidebarBottomBar<Trailing: View>: View {
    let addTitle: String
    let addHelp: String
    var addDisabled = false
    let add: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    /// Attached with `.safeAreaBar(edge: .bottom)`, so the list scrolls under
    /// it with the system's scroll-edge effect instead of a divider.
    var body: some View {
        HStack(spacing: 8) {
            Button(action: add) {
                Label(addTitle, systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .disabled(addDisabled)
            .help(addHelp)
            Spacer()
            trailing()
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

/// Correcting a transcription error in the shared anonymized text (G7).
struct TurnEditSheet: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let turn: SpeakerTurn
    @State private var text = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(turn.speakerLabel)’s Turn").font(.headline)
            CautionLabel(
                "Edits to shared text are not checked for identifiers. Don’t type names or other identifying details.",
                systemImage: "exclamationmark.shield.fill"
            )
            .font(.callout)
            TextEditor(text: $text)
                .focused($editorFocused)
                .font(.body)
                .frame(minWidth: 520, minHeight: 200)
                .border(.separator)
                .onAppear { editorFocused = true }
            Text("Codings and notes on this turn move with the text.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.perform { try TurnEditService($0).edit(turn, newText: text) }
                    model.selection = nil
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text == turn.text || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .onAppear { text = turn.text }
    }
}

extension SpeakerTurn: @retroactive Identifiable {}
