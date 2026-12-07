import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

/// The iPad workspace (G1): a two-column split view with the project sidebar
/// (transcripts, codebook, filter) and the transcript, plus a trailing
/// inspector (selection and team panels) that stays hidden until asked for.
struct CompactWorkspaceView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldLayout) private var foldLayout
    @State private var collapsedForInspector = false
    @State private var collapsedForFold = false

    var body: some View {
        Group {
            if case .columns(let fold, _) = foldLayout, sizeClass == .regular {
                FoldColumns(fold: fold) { sidebar }
            } else if foldLayout.isStacked, sizeClass == .regular {
                // A side-to-side fold: the transcript and its controls take
                // the whole window (the split view would overlay its sidebar
                // here); Projects and the transcript switcher are in its bar.
                NavigationStack { TranscriptDetail() }
            } else {
                splitView
            }
        }
        .modifier(WorkspaceStateHandlers(collapsedForFold: $collapsedForFold))
        .modifier(WorkspaceChrome())
    }

    /// The transcript list and the screens pushed from it.
    private var sidebar: some View {
        @Bindable var model = model
        return NavigationStack(path: $model.sidebarPath) {
            SidebarRootView()
                .navigationDestination(for: SidebarRoute.self) { route in
                    switch route {
                    case .panel(let panel): SidebarPanelView(panel: panel)
                    case .code(let id): CodeDetailLoader(id: id)
                    }
                }
        }
    }

    private var splitView: some View {
        @Bindable var model = model
        return GeometryReader { geo in
            // In compact width (narrow Split View or Stage Manager windows) the
            // columns collapse into one stack; `compactColumn` picks the one shown.
            NavigationSplitView(columnVisibility: $model.columnVisibility, preferredCompactColumn: $model.compactColumn) {
                sidebar
                    .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
            } detail: {
                NavigationStack {
                    TranscriptDetail()
                }
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: model.showInspector) {
                // Portrait iPads can't fit sidebar, transcript, and inspector side by
                // side: hide the sidebar while the inspector is open, then restore it.
                // (In compact width the inspector is a sheet; nothing to make room for.)
                if model.showInspector, sizeClass == .regular, geo.size.width < 1200,
                    model.columnVisibility != .detailOnly
                {
                    model.columnVisibility = .detailOnly
                    collapsedForInspector = true
                } else if !model.showInspector, collapsedForInspector {
                    model.columnVisibility = .all
                    collapsedForInspector = false
                }
            }
        }
    }
}

/// Keeps the workspace's state across size-class and fold changes.
private struct WorkspaceStateHandlers: ViewModifier {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldLayout) private var foldLayout
    @Binding var collapsedForFold: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: sizeClass, initial: true) { old, new in
                model.isCompact = new == .compact
                // Folding or unfolding a foldable changes the size class: stay
                // on the open transcript and scroll back to the selection.
                if old != new {
                    if model.transcript != nil { model.compactColumn = .detail }
                    model.focusToken &+= 1
                }
            }
            // A new fold layout rebuilds the transcript: back to the selection.
            .onChange(of: foldLayout.kind) { model.focusToken &+= 1 }
            // A side-to-side fold puts the controls in the lower half; the
            // sidebar would split the upper half again, so it steps aside.
            .onChange(of: foldLayout.isStacked, initial: true) { _, stacked in
                if stacked, model.columnVisibility != .detailOnly {
                    model.columnVisibility = .detailOnly
                    collapsedForFold = true
                } else if !stacked, collapsedForFold {
                    model.columnVisibility = .all
                    collapsedForFold = false
                }
            }
    }
}

/// A top-to-bottom fold: one pane on each side of it, never anything across
/// it. A split view would overlay its sidebar at this width, so the two
/// halves are laid out directly. The transcript always keeps the trailing
/// half (so it isn't rebuilt and doesn't lose its place); the leading half
/// is the sidebar, or the inspector when it's open.
private struct FoldColumns<Sidebar: View>: View {
    @Environment(WorkspaceModel.self) private var model
    let fold: CGRect
    @ViewBuilder let sidebar: () -> Sidebar

    var body: some View {
        GeometryReader { geo in
            let leading = min(max(0, fold.minX - geo.frame(in: .global).minX), geo.size.width)
            HStack(spacing: 0) {
                Group {
                    if model.showInspector { InspectorPanel() } else { sidebar() }
                }
                .frame(width: leading)
                hinge
                transcript
            }
        }
    }

    private var transcript: some View {
        NavigationStack { TranscriptDetail() }
    }

    /// The fold itself: nothing is drawn across it.
    private var hinge: some View {
        Color(uiColor: .systemBackground).frame(width: fold.width)
    }
}

/// The sheets, alerts, and menu bar hookup every workspace scene has (the
/// project window and transcript windows).
struct WorkspaceChrome: ViewModifier {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(isPresented: $model.showImport) {
                ImportFlowView().environment(model).environment(app)
            }
            .sheet(isPresented: $model.showProjectSettings) {
                ProjectSettingsView().environment(model).environment(app)
            }
            .sheet(item: $model.editingTurn) { turn in
                TurnEditSheet(turn: turn).environment(model)
            }
            .sheet(isPresented: $model.showNewCode) { NewCodeSheet().environment(model) }
            .focusedSceneValue(\.workspace, model)
            .onAppear { model.undoManager = undoManager }
            .onChange(of: undoManager) { _, um in model.undoManager = um }
            .onDisappear { model.detachUndo() }
            // Presented here unless a sheet (inspector or quick code on a
            // phone) is up and presents them itself.
            .modifier(CodingAlerts(isActive: model.sheetAlertHosts == 0))
    }
}

/// The confirmations and errors coding edits raise: removing another
/// coder's coding, resolving a disagreement, and what went wrong.
struct CodingAlerts: ViewModifier {
    @Environment(WorkspaceModel.self) private var model
    let isActive: Bool

    private var removalOwner: String { model.displayName(model.pendingRemoval?.coderID ?? "") }
    private var removalTitle: String {
        "Remove \(removalOwner)’s “\(model.pendingRemoval?.code?.name ?? "")” Coding?"
    }

    func body(content: Content) -> some View {
        content
            .alert(
                removalTitle,
                isPresented: Binding(
                    get: { isActive && model.pendingRemoval != nil }, set: { if !$0 { model.pendingRemoval = nil } })
            ) {
                Button("Remove Coding", role: .destructive) { model.confirmPendingRemoval() }
                Button("Cancel", role: .cancel) { model.pendingRemoval = nil }
            } message: {
                Text("\(removalOwner) will see that you removed it.")
            }
            .alert(
                "Replace Codes for \(model.pendingResolve?.coderNames.count ?? 2) Coders?",
                isPresented: Binding(
                    get: { isActive && model.pendingResolve != nil }, set: { if !$0 { model.pendingResolve = nil } })
            ) {
                Button("Resolve") { model.confirmPendingResolve() }
                Button("Cancel", role: .cancel) { model.pendingResolve = nil }
            } message: {
                Text(
                    "\(ListFormatter.localizedString(byJoining: model.pendingResolve?.coderNames ?? [])) will each have only the agreed codes on this text."
                )
            }
            .alert(
                "The Action Couldn’t Be Completed",
                isPresented: Binding(
                    get: { isActive && model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
            ) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
    }
}

/// `CodingAlerts` for a sheet over the workspace: while it's up, its alerts
/// present from it (a presenting view can't present another alert).
struct SheetCodingAlerts: ViewModifier {
    @Environment(WorkspaceModel.self) private var model
    let isSheet: Bool

    func body(content: Content) -> some View {
        if isSheet {
            content
                .modifier(CodingAlerts(isActive: true))
                .onAppear { model.sheetAlertHosts += 1 }
                .onDisappear { model.sheetAlertHosts -= 1 }
        } else {
            content
        }
    }
}

// MARK: - Sidebar

struct SidebarRootView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.closeProject) private var closeProject
    @State private var confirmDelete: Transcript?

    var body: some View {
        _ = app.changeToken
        // The current transcript is the sidebar's selection (the system
        // highlight), as in other iPad sidebars.
        let current = Binding<Transcript?>(
            get: { model.transcript },
            set: { t in
                guard let t, t != model.transcript else { return }
                model.transcript = t
                model.selection = nil
                // In compact width (narrow Split View or Stage Manager windows)
                // the columns stack: move on to the transcript.
                model.compactColumn = .detail
            })
        return List(selection: current) {
            Section("Transcripts") {
                ForEach(model.project.orderedTranscripts, id: \.objectID) { t in
                    TranscriptSidebarRow(transcript: t) { confirmDelete = t }
                        .tag(t)
                        // On the row, so the iPad popover points at it.
                        .confirmationDialog(
                            "Delete “\(t.title)”?",
                            isPresented: Binding(get: { confirmDelete == t }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible
                        ) {
                            Button("Delete Transcript", role: .destructive) { delete(t) }
                        } message: {
                            Text("This removes the transcript and every coder’s codings and notes on it. You can’t undo this.")
                        }
                }
                // The workspace's one Import entry point (plus the empty
                // transcript's button and File > Import Interview…).
                Button {
                    model.showImport = true
                } label: {
                    Label("Import Interview…", systemImage: "plus")
                }
                .disabled(!app.assets.isReady)
                // Drop a recording or .txt transcript on the row to import it.
                .dropDestination(for: DroppedFile.self) { files, _ in
                    if let file = files.first { model.importDropped(file.url) }
                }
            }

            Section("Coding") {
                row(.codebook, badge: model.project.activeCodes.count)
                row(.filter, badge: model.filterCodes.count)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(model.project.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    closeProject()
                } label: {
                    Label("Projects", systemImage: "chevron.backward")
                        .labelStyle(.titleAndIcon)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareProjectButton(project: model.project)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.showProjectSettings = true
                } label: {
                    Label("Project Settings", systemImage: "gearshape")
                }
                .help("Project name and model policy")
            }
        }
    }

    private func delete(_ t: Transcript) {
        model.perform { try ProjectService($0).delete(t) }
        if model.transcript == t || model.transcript?.isDeleted == true {
            model.transcript = model.project.orderedTranscripts.first { !$0.isDeleted }
        }
        model.selection = nil
        confirmDelete = nil
    }

    private func row(_ panel: SidebarPanel, badge: Int) -> some View {
        NavigationLink(value: SidebarRoute.panel(panel)) {
            Label(panel.rawValue, systemImage: panel.symbol)
        }
        .badge(badge)
    }
}

/// One transcript in the sidebar: select it to show it, swipe or touch and
/// hold to delete or open it in its own window.
struct TranscriptSidebarRow: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    let transcript: Transcript
    let delete: () -> Void

    var body: some View {
        let audio = model.app.hasAudio(transcript)
        Label(transcript.title, systemImage: audio ? "waveform" : "doc.text")
            .badge(Text("\(transcript.turns.count) turns"))
            .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            }
            .contextMenu {
                if supportsMultipleWindows, let id = model.windowID(for: transcript) {
                    Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                        openWindow(id: TranscriptWindow.sceneID, value: id)
                    }
                    Divider()
                }
                if model.app.hasAudio(transcript) {
                    Button(
                        model.app.recordingWords(for: transcript) == nil ? "Improve Sentence Timing" : "Re-time from Recording",
                        systemImage: "waveform.badge.magnifyingglass"
                    ) { model.retime(transcript) }
                    .disabled(model.app.retiming.contains(transcript.objectID) || !model.app.assets.isReady)
                    Divider()
                }
                Button("Delete Transcript…", systemImage: "trash", role: .destructive, action: delete)
            }
    }
}

struct SidebarPanelView: View {
    let panel: SidebarPanel

    var body: some View {
        switch panel {
        case .codebook: CodebookPanel()
        case .filter: FilterPanel()
        }
    }
}

// MARK: - Detail

/// The transcript with its title and counts in the navigation bar, the
/// floating playback bar (when this iPad has the recording), the quick-code
/// popover, and the inspector.
struct TranscriptDetail: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.foldLayout) private var foldLayout

    var body: some View {
        chrome(Group {
            if let t = model.transcript, !t.isDeleted, case .stacked(let fold, let propped) = foldLayout {
                // A side-to-side fold: the transcript on the upper half, the
                // controls on the lower, and nothing drawn across the fold.
                GeometryReader { geo in
                    let frame = geo.frame(in: .global)
                    let top = max(0, fold.minY - frame.minY)
                    let lower = max(top, fold.maxY - frame.minY)
                    VStack(spacing: 0) {
                        transcript(t).frame(height: top)
                        Color.clear.frame(height: lower - top)
                        FoldControls(transcript: t, propped: propped)
                    }
                }
            } else {
                content
            }
        })
    }

    @ViewBuilder private var content: some View {
        if let t = model.transcript, !t.isDeleted {
            transcript(t)
                .ignoresSafeArea(.container, edges: .bottom)
                .overlay(alignment: .bottom) {
                    if app.hasAudio(t) {
                        // Its measured height (it grows with Dynamic Type)
                        // keeps the last lines scrollable above it.
                        PlaybackBar(transcript: t)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                model.playbackBarHeight = $0
                            }
                    }
                }
        } else if model.isSingleTranscript {
            ContentUnavailableView(
                "Transcript Deleted", systemImage: "doc.questionmark",
                description: Text("This transcript was removed from the project."))
        } else {
            ContentUnavailableView {
                Label("No Transcripts", systemImage: "doc.text")
            } description: {
                Text("Import a recording or a plain-text interview. Glade flags possible identifiers on \(DeviceNoun.this) before anything is shared.")
            } actions: {
                Button("Import Interview…") { model.showImport = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!app.assets.isReady)
            }
            .dropDestination(for: DroppedFile.self) { files, _ in
                if let file = files.first { model.importDropped(file.url) }
            }
        }
    }

    /// The transcript text with its quick-code popover.
    private func transcript(_ t: Transcript) -> some View {
        @Bindable var model = model
        return TranscriptViewiOS(transcript: t)
                    .popover(
                        item: $model.quickCode,
                        attachmentAnchor: .rect(.rect(model.quickCode?.anchor ?? .zero))
                    ) { request in
                        QuickCodeView(
                            request: request, isSheet: popoverIsSheet,
                            showDetails: showDetails, close: { model.quickCode = nil })
                            .environment(model)
                            // A sheet when it's shown as one, so its alerts
                            // can present over it.
                            .modifier(SheetCodingAlerts(isSheet: popoverIsSheet))
                            .presentationCompactAdaptation(.sheet)
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                    }
    }

    /// The inspector, title, and toolbar. The inspector goes before the title
    /// and toolbar so they reach the navigation bar (modifiers inside the
    /// inspector's content don't).
    private func chrome(_ content: some View) -> some View {
        @Bindable var model = model
        return content
            // On a top-to-bottom fold, FoldColumns shows the inspector in the
            // other half instead.
            .inspector(isPresented: inFoldColumns ? .constant(false) : $model.showInspector) {
                InspectorPanel()
                    .inspectorColumnWidth(min: 320, ideal: inspectorWidth, max: max(440, inspectorWidth))
            }
            .navigationTitle(model.transcript.map { $0.isDeleted ? "Glade" : $0.title } ?? "Glade")
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { TranscriptToolbar() }
    }

    private var inspectorWidth: CGFloat { 360 }

    private var inFoldColumns: Bool {
        if case .columns = foldLayout, sizeClass == .regular { return true }
        return false
    }

    /// Counts under the title, so the transcript has one heading.
    private var subtitle: String {
        _ = app.changeToken
        guard let t = model.transcript, !t.isDeleted else { return "" }
        let codings = t.turns.flatMap(\.codings).filter { !$0.isDeleted && model.isVisible($0) }.count
        let counts = "\(t.turns.count) turns · \(codings) coding\(codings == 1 ? "" : "s")"
        return model.isSingleTranscript ? "\(model.project.name) — \(counts)" : counts
    }

    /// The quick-code popover adapts to a sheet in compact width and in
    /// compact height (large phones in landscape).
    private var popoverIsSheet: Bool { sizeClass == .compact || verticalSizeClass == .compact }

    private func showDetails() {
        model.quickCode = nil
        model.inspectorTab = .selection
        if popoverIsSheet {
            // The compact inspector is a sheet: wait for the popover's sheet to go.
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                model.showInspector = true
            }
        } else {
            model.showInspector = true
        }
    }
}

/// The transcript's navigation bar items: the transcript menu, the
/// highlighted code, Individual / All, and the inspector. (Text size lives in
/// Glade Settings.)
struct TranscriptToolbar: ToolbarContent {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.closeProject) private var closeProject

    var body: some ToolbarContent {
        @Bindable var model = model
        // With the sidebar hidden (regular width), its Projects button and
        // transcript list move here; when it shows, they'd only repeat it. In
        // compact width the back button leads to both.
        if !model.isSingleTranscript, sizeClass == .regular, model.columnVisibility == .detailOnly {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    closeProject()
                } label: {
                    Label("Projects", systemImage: "rectangle.grid.2x2")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Transcript", selection: $model.transcript) {
                        ForEach(model.project.orderedTranscripts, id: \.objectID) { t in
                            Text(t.title).tag(Optional(t))
                        }
                    }
                } label: {
                    Label("Transcripts", systemImage: "doc.on.doc")
                }
                .disabled(model.project.transcripts.isEmpty)
            }
        }
        if let code = model.highlightedCode {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.highlightedCode = nil
                } label: {
                    HStack(spacing: 6) {
                        CodeSwatch(code: code)
                        // On a phone the bar has no room for the name.
                        if sizeClass != .compact { Text(code.name).lineLimit(1) }
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Stop highlighting \(code.name)")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        if sizeClass != .compact {
            ToolbarItem(placement: .topBarTrailing) {
                Picker("Coders", selection: viewMode) {
                    Image(systemName: "person")
                        .accessibilityLabel("Individual")
                        .tag(ViewMode.individual)
                    Image(systemName: "person.2")
                        .accessibilityLabel("All Coders")
                        .tag(ViewMode.all)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help(model.viewMode == .all ? "Showing every coder’s codings (All Coders)" : "Showing only your codings (Individual)")
                .accessibilityLabel("Coders")
                .accessibilityHint("Individual shows only your codings and notes; All Coders shows everyone’s.")
            }
            // The segmented control is glass already; don't wrap it in the bar's glass too.
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            let waiting = model.attentionCount
            if sizeClass == .compact {
                // A phone's bar fits one button: tap for the inspector, touch
                // and hold for whose codings to show.
                Menu {
                    Picker("Show Codings", selection: viewMode) {
                        Label("Only Mine", systemImage: "person").tag(ViewMode.individual)
                        Label("All Coders", systemImage: "person.2").tag(ViewMode.all)
                    }
                    // A phone otherwise reaches Find only with a keyboard (⌘F).
                    Button("Find in Transcript", systemImage: "magnifyingglass") { model.findToken &+= 1 }
                        .disabled(model.transcript == nil)
                } label: {
                    Label("Show Inspector", systemImage: "sidebar.trailing")
                } primaryAction: {
                    model.showInspector.toggle()
                }
                .badge(model.showInspector ? 0 : waiting)
                .accessibilityValue(waiting > 0 ? "\(waiting) waiting" : "")
                .accessibilityHint("Touch and hold to choose whose codings to show.")
            } else {
                Button {
                    model.showInspector.toggle()
                } label: {
                    Label(model.showInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
                }
                .badge(model.showInspector ? 0 : waiting)
                .help(waiting > 0 ? "Inspector — \(waiting) waiting in Review and Notices" : "Inspector")
                .accessibilityValue(waiting > 0 ? "\(waiting) waiting" : "")
            }
        }
    }

    private var viewMode: Binding<ViewMode> {
        Binding(get: { model.viewMode }, set: { model.viewMode = $0 })
    }
}

/// Correcting a transcription error in the shared anonymized text (G7).
struct TurnEditSheet: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let turn: SpeakerTurn
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CautionLabel(
                        "Edits to shared text are not checked for identifiers. Don’t type names or other identifying details.",
                        systemImage: "exclamationmark.shield.fill"
                    )
                }
                Section {
                    TextEditor(text: $text)
                        // Room for the keyboard on a phone in landscape.
                        .frame(minHeight: verticalSizeClass == .compact ? 120 : 240)
                } footer: {
                    Text("Codings and notes on this turn move with the text.")
                }
            }
            .navigationTitle("Edit \(turn.speakerLabel)’s Turn")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(text != turn.text)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CancelEditingButton(isDirty: text != turn.text) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.perform { try TurnEditService($0).edit(turn, newText: text) }
                        model.selection = nil
                        dismiss()
                    }
                    .disabled(text == turn.text || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear { text = turn.text }
    }
}
