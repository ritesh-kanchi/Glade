import CoreData
import Foundation
import GladeAssistant
import GladeCodebook
import GladeCollab
import GladeEmbeddings
import GladeModels
import GladeStore
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A file dropped from Files or another app. Drops hand over a file that may
/// only be readable during the drop, so it's copied into a temporary folder
/// first (keeping its name, so its type can be told from the extension).
struct DroppedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let dir = FileManager.default.temporaryDirectory.appending(path: "dropped-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appending(path: received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return DroppedFile(url: copy)
        }
    }
}

/// A selection inside one speaker turn (UTF-16 range in the turn's text).
struct TurnSelection: Equatable {
    let turn: SpeakerTurn
    let range: NSRange

    /// False once the turn is gone or its text no longer covers the range: a
    /// collaborator's edit arriving from iCloud can shorten or delete the turn
    /// underneath a selection.
    var isValid: Bool {
        guard !turn.isDeleted, turn.managedObjectContext != nil else { return false }
        return range.location >= 0 && NSMaxRange(range) <= (turn.text as NSString).length
    }

    /// The selected text; empty when the selection is no longer valid.
    var text: String { isValid ? (turn.text as NSString).substring(with: range) : "" }
}

/// The panels reachable from the workspace sidebar. The team panels (review,
/// notes, disagreements, notices) live in the inspector, as on the Mac.
enum SidebarPanel: String, Hashable, CaseIterable, Identifiable {
    case codebook = "Codebook"
    case filter = "Filter"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .codebook: "books.vertical"
        case .filter: "line.3.horizontal.decrease.circle"
        }
    }
    /// ⌘2–⌘3 (⌘1 is the transcript list), as on the Mac.
    var shortcut: KeyboardShortcut {
        switch self {
        case .codebook: KeyboardShortcut("2")
        case .filter: KeyboardShortcut("3")
        }
    }
}

/// The inspector's panels, switched with its segmented control or
/// View > Inspector Panel (⌥⌘1–⌥⌘5).
enum InspectorTab: String, CaseIterable, Identifiable {
    case selection = "Selection"
    case review = "Review"
    case notes = "Notes"
    case disagreements = "Disagreements"
    case notices = "Notices"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .selection: "text.cursor"
        case .review: "checklist"
        case .notes: "note.text"
        case .disagreements: "exclamationmark.bubble"
        case .notices: "bell"
        }
    }
    var shortcut: KeyboardShortcut {
        switch self {
        case .selection: KeyboardShortcut("1", modifiers: [.command, .option])
        case .review: KeyboardShortcut("2", modifiers: [.command, .option])
        case .notes: KeyboardShortcut("3", modifiers: [.command, .option])
        case .disagreements: KeyboardShortcut("4", modifiers: [.command, .option])
        case .notices: KeyboardShortcut("5", modifiers: [.command, .option])
        }
    }
}

/// Identifies a window (scene) showing one transcript.
struct TranscriptWindowID: Codable, Hashable {
    let project: UUID
    let transcript: UUID
}

/// A request to show the quick-code popover for a selection. `anchor` is the
/// selection's last visible line, in the transcript view's coordinates.
struct QuickCodeRequest: Identifiable {
    let id = UUID()
    let selection: TurnSelection
    let anchor: CGRect
    /// Put the cursor in the search field right away (⌘K, or Code… in the
    /// edit menu); a tap on a highlight just shows the codes on it.
    let focusField: Bool
}

/// A screen pushed onto the sidebar's navigation stack.
enum SidebarRoute: Hashable {
    case panel(SidebarPanel)
    case code(NSManagedObjectID)
}

/// How the Filter panel combines the selected codes.
enum FilterMatch: String, CaseIterable, Identifiable {
    case any = "Any Code"
    case all = "All Codes"
    var id: String { rawValue }
}

/// Per-scene state for one project's workspace.
@MainActor
@Observable
final class WorkspaceModel {
    let app: AppModel
    let project: Project
    var transcript: Transcript?
    var selection: TurnSelection?
    /// The inspector stays closed until asked for: coding happens in the
    /// quick-code popover, and its Details button opens the inspector.
    var showInspector = false
    var inspectorTab: InspectorTab = .selection
    /// The quick-code popover over the transcript selection, when shown.
    var quickCode: QuickCodeRequest?
    /// Bumped to ask the transcript view to show the quick-code popover for
    /// the current selection (Coding > Apply Code…, ⌘K).
    var quickCodeToken = 0
    /// A window showing one transcript only (no sidebar).
    let isSingleTranscript: Bool
    /// Keep the sentence being played in view while audio plays.
    var followsPlayback = true
    /// The playback slider is being dragged: the position (and the sentence
    /// marker) follow it, and the transcript scrolls to keep the marker in view.
    var isScrubbing = false
    var columnVisibility: NavigationSplitViewVisibility = .all
    /// The column shown when the split view collapses in compact width.
    var compactColumn: NavigationSplitViewColumn = .detail
    var sidebarPath: [SidebarRoute] = []
    /// Bumped to scroll the transcript to the current selection.
    var focusToken = 0
    var highlightedCode: Code?
    var errorMessage: String?
    var showImport = false
    var showProjectSettings = false
    var editingTurn: SpeakerTurn?
    /// Set by the transcript's edit menu to move focus to the note field.
    var focusNoteField = false
    /// Set by Apply Code… (⌘K) to move focus to the code search field.
    var focusCodeField = false
    /// The New Code sheet (Coding > New Code…, or + in the Codebook).
    var showNewCode = false
    /// The scene's undo manager (set by the workspace root view), where coding
    /// edits register their inverse.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Bumped to open the transcript's find navigator (Find in Transcript).
    var findToken = 0
    /// Compact width (iPhone, narrow iPad windows), set by the workspace
    /// root: the inspector is then a sheet over the transcript.
    var isCompact = false
    /// The floating playback bar's height, measured; the transcript keeps
    /// this much room to scroll its last lines above the bar.
    var playbackBarHeight: CGFloat = 0
    /// The first character in view when the reader last stopped scrolling,
    /// so a rebuilt transcript view (folding, a layout change) keeps its place.
    @ObservationIgnored var readingPosition: (transcript: NSManagedObjectID, offset: Int)?
    /// Sheets over the workspace that present `CodingAlerts` themselves (the
    /// root can't present while they're up).
    var sheetAlertHosts = 0
    /// Another coder's coding waiting for confirmation before it's removed.
    var pendingRemoval: Coding?
    /// A disagreement resolution waiting for confirmation.
    var pendingResolve: PendingResolve?

    // Filter panel state (kept here so it survives navigation).
    var filterCodes: Set<Code> = [] {
        didSet { if filterCodes != oldValue { filterCombination = nil } }
    }
    var filterMatch: FilterMatch = .any {
        didSet { filterCombination = nil }
    }
    var filterCoder: String? {
        didSet { filterCombination = nil }
    }
    /// A bar picked in the Filter overlap chart (an `OverlapCombination.id`):
    /// the excerpt list then shows only that combination's stretches.
    var filterCombination: String?

    // Assistant state
    var runningGroups: [NSManagedObjectID: Task<Void, Never>] = [:]
    var runProgress: [NSManagedObjectID: (Int, Int)] = [:]
    var shownGroups: Set<NSManagedObjectID> = []
    @ObservationIgnored private(set) var index: CodeVectorIndex
    @ObservationIgnored private var cachedViewMode: (token: Int, mode: ViewMode)?
    private var indexTask: Task<Void, Never>?
    private var dirtyCodes: Set<NSManagedObjectID> = []

    #if DEBUG
        /// The import sheet's current step, for the `-GladeDemo` walkthrough.
        var demoImportStep = ""
        /// How the import sheet starts in the demo: "" (sample text), "full"
        /// (sample recording through AudioImporter), or "diarize" (speaker
        /// separation only, for simulators without on-device transcription).
        var demoAudioMode = ""
    #endif

    init(app: AppModel, project: Project, transcript: Transcript? = nil) {
        self.app = app
        self.project = project
        self.transcript = transcript ?? project.orderedTranscripts.first
        self.isSingleTranscript = transcript != nil
        self.index = CodeVectorIndex(provider: app.embeddingProvider)
        rebuildIndex()
        watchEmbeddingProvider()
        NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: app.controller.viewContext, queue: .main
        ) { [weak self] note in
            let changed = Self.changedCodes(note)
            MainActor.assumeIsolated {
                self?.codesChanged(changed)
                self?.dropStaleSelection()
            }
        }
    }

    /// Clears a selection whose turn was deleted or shortened underneath it
    /// (local edits clear it themselves; this covers changes merged from iCloud).
    private func dropStaleSelection() {
        if let selection, !selection.isValid { self.selection = nil }
    }

    var ctx: EditContext? { app.editContext() }
    var coderID: String { app.coderID ?? "" }

    var viewMode: ViewMode {
        // `isVisible` asks once per coding and note, so fetch the setting once
        // per view-context change instead of on every call.
        get {
            let token = app.changeToken
            if let cached = cachedViewMode, cached.token == token { return cached.mode }
            let mode = app.deviceSettings.settings().viewMode
            cachedViewMode = (token, mode)
            return mode
        }
        set {
            try? app.deviceSettings.update { $0.viewMode = newValue }
            cachedViewMode = nil
        }
    }

    // MARK: Visibility (G8)

    func isVisible(_ coding: Coding) -> Bool { viewMode == .all || coding.coderID == coderID }
    func isVisible(_ note: Note) -> Bool { viewMode == .all || note.authorCoderID == coderID }

    func visibleCodings(in turn: SpeakerTurn) -> [Coding] {
        turn.codings.filter { !$0.isDeleted && $0.code != nil && isVisible($0) }
            .sorted { ($0.startOffset, $0.endOffset) < ($1.startOffset, $1.endOffset) }
    }

    func visibleNotes(in turn: SpeakerTurn) -> [Note] {
        turn.notes.filter { !$0.isDeleted && isVisible($0) }.sorted { $0.startOffset < $1.startOffset }
    }

    /// Visible codings of one code, in transcript order.
    func visibleCodings(of code: Code) -> [Coding] {
        let order = Dictionary(
            uniqueKeysWithValues: project.orderedTranscripts.enumerated().map { ($0.element.objectID, $0.offset) })
        return code.codings.filter { !$0.isDeleted && isVisible($0) && $0.turn != nil }
            .sorted {
                let a = ($0.turn?.transcript.flatMap { order[$0.objectID] } ?? 0, $0.turn?.index ?? 0, $0.startOffset)
                let b = ($1.turn?.transcript.flatMap { order[$0.objectID] } ?? 0, $1.turn?.index ?? 0, $1.startOffset)
                return a < b
            }
    }

    func displayName(_ coderID: String) -> String { app.identity.displayName(for: coderID) }

    /// A file dropped on the transcript list or empty transcript, waiting for
    /// the import sheet to pick it up.
    var pendingImportURL: URL?

    /// Opens Import with a dropped recording or .txt transcript already
    /// chosen. Returns false for files Glade can't import.
    @discardableResult
    func importDropped(_ url: URL) -> Bool {
        guard !isSingleTranscript, app.assets.isReady, Self.importKind(of: url) != nil else { return false }
        pendingImportURL = url
        showImport = true
        return true
    }

    enum ImportKind { case audio, text }

    static func importKind(of url: URL) -> ImportKind? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .audio) || type.conforms(to: .movie) { return .audio }
        if type.conforms(to: .plainText) { return .text }
        return nil
    }

    // MARK: Actions

    /// Runs an edit; on failure rolls back and shows the error. Returns
    /// whether it succeeded (undo is registered only for edits that happened).
    @discardableResult
    func perform(_ body: (EditContext) throws -> Void) -> Bool {
        guard let ctx else {
            errorMessage = "Waiting for your coder identity. Try again in a moment."
            return false
        }
        do {
            try body(ctx)
            return true
        } catch {
            app.controller.viewContext.rollback()
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Shows a coding or note in the transcript and selects its text.
    func reveal(_ object: NSManagedObject) {
        revealing()
        if let c = object as? Coding, let t = c.turn?.transcript {
            transcript = t
            selection = c.turn.map { TurnSelection(turn: $0, range: c.range) }
        } else if let n = object as? Note, let t = n.turn?.transcript {
            transcript = t
            selection = n.turn.map { TurnSelection(turn: $0, range: n.range) }
        }
        focusToken &+= 1
    }

    /// Showing something in the transcript: in compact width the inspector
    /// sheet would cover it, so it closes.
    private func revealing() {
        compactColumn = .detail
        if isCompact { showInspector = false }
    }

    func reveal(turn: SpeakerTurn, range: NSRange) {
        revealing()
        transcript = turn.transcript
        selection = TurnSelection(turn: turn, range: range)
        focusToken &+= 1
    }

    func open(_ panel: SidebarPanel) {
        guard !isSingleTranscript else { return }
        sidebarPath = [.panel(panel)]
        compactColumn = .sidebar
        if columnVisibility == .detailOnly { columnVisibility = .all }
    }

    /// Pops the sidebar back to the transcript list (View > Transcripts, ⌘1).
    func showTranscriptList() {
        guard !isSingleTranscript else { return }
        sidebarPath = []
        compactColumn = .sidebar
        if columnVisibility == .detailOnly { columnVisibility = .all }
    }

    /// Shows the Selection inspector and focuses its code search or note field (⌥⌘K).
    func focusInspector(note: Bool) {
        quickCode = nil
        inspectorTab = .selection
        showInspector = true
        if note { focusNoteField = true } else { focusCodeField = true }
    }

    /// Shows one of the inspector's panels.
    func open(_ tab: InspectorTab) {
        inspectorTab = tab
        showInspector = true
    }

    /// Coding > Apply Code… (⌘K): the quick-code popover over the selection,
    /// or the inspector's code field when no transcript is on screen.
    func requestQuickCode() {
        guard selection != nil else { return }
        // The transcript view falls back to the inspector when it is off screen.
        if transcript != nil { quickCodeToken &+= 1 } else { focusInspector(note: false) }
    }

    /// The window identity for opening a transcript in its own window.
    func windowID(for t: Transcript) -> TranscriptWindowID? {
        guard let p = project.id, let id = t.id else { return nil }
        return TranscriptWindowID(project: p, transcript: id)
    }

    /// Review items and notices waiting, for the badge on the Inspector
    /// button (the inspector starts hidden).
    var attentionCount: Int {
        _ = app.changeToken
        guard let ctx else { return 0 }
        return ReviewQueue(ctx).items(in: project).count + NoticeFeed(ctx).notices(for: project).count
    }

    // MARK: Follow-along audio

    /// The player key for a transcript's recording.
    func audioKey(for t: Transcript) -> String { t.objectID.uriRepresentation().absoluteString }

    /// Whether the follow-along player is on this transcript (playing or paused).
    func isFollowing(_ t: Transcript) -> Bool { app.player.transcriptKey == audioKey(for: t) }

    func togglePlayback(_ t: Transcript) {
        guard let url = app.audioURL(for: t) else { return }
        app.player.nowPlayingTitle = t.title
        app.player.toggleTranscript(url, key: audioKey(for: t))
    }

    /// Moves the follow-along position by `delta` seconds.
    func skip(_ t: Transcript, by delta: Double) {
        let now = isFollowing(t) ? app.player.currentTime : 0
        seek(t, to: now + delta)
    }

    /// Starts follow-along playback at a time in the recording.
    func play(_ t: Transcript, from time: Double) {
        guard let url = app.audioURL(for: t) else { return }
        app.player.nowPlayingTitle = t.title
        app.player.playTranscript(url, key: audioKey(for: t), from: time)
    }

    /// Recovers word times from the recording (Improve Sentence Timing).
    func retime(_ t: Transcript) {
        Task {
            do { try await app.retime(t) } catch { errorMessage = error.localizedDescription }
        }
    }

    func seek(_ t: Transcript, to time: Double) {
        guard let url = app.audioURL(for: t) else { return }
        app.player.seek(url, key: audioKey(for: t), to: time)
    }

    // MARK: Assistant

    var assistantAvailable: Bool { app.provider.isAssistantAvailable }

    func askAssistant(for group: ReviewQueue.Group) {
        guard let ctx, runningGroups[group.id] == nil else { return }
        let code = group.code
        let id = group.id
        let pipeline = RedefinitionPipeline(ctx: ctx, provider: app.provider, index: index)
        runningGroups[id] = Task { [weak self] in
            let summary = await pipeline.run(code: code) { done, total in
                self?.runProgress[id] = (done, total)
            }
            self?.runningGroups[id] = nil
            self?.runProgress[id] = nil
            if summary.stopReason != "completed", summary.stopReason != "cancelled" {
                self?.errorMessage = "The assistant stopped: \(summary.stopReason). Items not reached stay in the queue."
            }
        }
    }

    func cancelAssistant(for group: ReviewQueue.Group) {
        runningGroups[group.id]?.cancel()
    }

    // MARK: Embeddings (TD4)

    /// `AppModel.start()` swaps in the contextual embedding provider once the
    /// language assets are installed, which can be after this workspace was
    /// created (a project window restored at launch). Rebuild the index on the
    /// new provider when that happens.
    private func watchEmbeddingProvider() {
        withObservationTracking {
            _ = app.embeddingProvider
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.index = CodeVectorIndex(provider: self.app.embeddingProvider)
                self.rebuildIndex()
                self.watchEmbeddingProvider()
            }
        }
    }

    func rebuildIndex() {
        indexTask?.cancel()
        let snapshots = project.codes.compactMap(CodeSnapshot.make)
        let index = index
        indexTask = Task.detached(priority: .utility) { await index.rebuild(snapshots) }
    }

    nonisolated static func changedCodes(_ note: Notification) -> Set<NSManagedObjectID> {
        var out: Set<NSManagedObjectID> = []
        for key in [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey] {
            guard let set = note.userInfo?[key] as? Set<NSManagedObject> else { continue }
            for o in set {
                if let c = o as? Code { out.insert(c.objectID) }
                if let c = o as? Coding, let code = c.code { out.insert(code.objectID) }
            }
        }
        return out
    }

    private func codesChanged(_ ids: Set<NSManagedObjectID>) {
        guard !ids.isEmpty else { return }
        dirtyCodes.formUnion(ids)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            self?.flushDirtyCodes()
        }
    }

    private func flushDirtyCodes() {
        guard !dirtyCodes.isEmpty else { return }
        let moc = app.controller.viewContext
        var updates: [CodeSnapshot] = []
        var removals: [UUID] = []
        for id in dirtyCodes {
            guard let code = try? moc.existingObject(with: id) as? Code, code.project == project else { continue }
            if let s = CodeSnapshot.make(code) { updates.append(s) } else if let cid = code.id { removals.append(cid) }
        }
        dirtyCodes.removeAll()
        let index = index
        Task.detached(priority: .utility) {
            for r in removals { await index.remove(r) }
            for s in updates { await index.update(s) }
        }
    }
}

// MARK: - Colors

/// A stable color per code, derived from its ID (same hash and values as the
/// Mac app). Colors adapt to light and dark mode so swatches stay visible and
/// highlighted text keeps enough contrast. Color is never the only cue: code
/// names sit next to every swatch, and the inspector lists the codes on a
/// selection.
enum CodeColor {
    static func color(for code: Code?) -> Color { Color(uiColor: uiColor(for: code)) }

    /// The swatch color: darker in light mode, lighter in dark mode.
    static func uiColor(for code: Code?) -> UIColor {
        guard let hue = hue(for: code) else { return .systemGray }
        return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1)
                : UIColor(hue: hue, saturation: 0.7, brightness: 0.72, alpha: 1)
        }
    }

    /// A background tint for highlighted transcript text. `strength` runs from
    /// 0 to 1; the alpha is capped lower in dark mode so white text on the tint
    /// stays above a 4.5:1 contrast ratio.
    static func highlight(for code: Code?, strength: Double) -> UIColor {
        let s = CGFloat(min(max(strength, 0), 1))
        guard let hue = hue(for: code) else { return UIColor.systemGray.withAlphaComponent(0.3 * s) }
        return UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 0.42 * s)
                : UIColor(hue: hue, saturation: 0.7, brightness: 0.72, alpha: 0.5 * s)
        }
    }

    private static func hue(for code: Code?) -> CGFloat? {
        guard let id = code?.id else { return nil }
        return CGFloat(CodePalette.hue(for: id))
    }
}

/// The color dot next to a code name. Decorative (the name carries the
/// meaning), so VoiceOver skips it; it scales with Dynamic Type.
struct CodeSwatch: View {
    let code: Code?
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 10
    init(code: Code?, size: CGFloat = 10) {
        self.code = code
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Circle()
            .fill(CodeColor.color(for: code))
            .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A caution message: the symbol carries the tint, the text stays in a
/// readable label color (orange text on white falls below 3:1 contrast).
struct CautionLabel: View {
    let text: String
    var systemImage: String
    var tint: Color

    init(_ text: String, systemImage: String = "exclamationmark.triangle.fill", tint: Color = .orange) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(tint)
        }
    }
}

extension SpeakerTurn: @retroactive Identifiable {}
