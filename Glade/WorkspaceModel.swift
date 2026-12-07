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
import UniformTypeIdentifiers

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

/// The workspace's main sections, switched from the top of the sidebar or with
/// View > Transcripts / Codebook / Filter (⌘1–⌘3).
enum WorkspaceTab: String, CaseIterable, Identifiable {
    case transcripts = "Transcripts"
    case codebook = "Codebook"
    case filter = "Filter"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .transcripts: "doc.text"
        case .codebook: "books.vertical"
        case .filter: "line.3.horizontal.decrease.circle"
        }
    }
    var shortcut: KeyEquivalent {
        switch self {
        case .transcripts: "1"
        case .codebook: "2"
        case .filter: "3"
        }
    }
}

/// Identifies a window showing one transcript.
struct TranscriptWindowID: Codable, Hashable {
    let project: UUID
    let transcript: UUID
}

/// Fields in the Selection inspector that menu commands can move focus to.
enum InspectorField: Hashable {
    case applyCode
    case note
}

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
    /// ⌥⌘1–⌥⌘5 in View > Inspector.
    var shortcut: KeyEquivalent {
        switch self {
        case .selection: "1"
        case .review: "2"
        case .notes: "3"
        case .disagreements: "4"
        case .notices: "5"
        }
    }
}

/// Per-window state for one project's workspace.
@MainActor
@Observable
final class WorkspaceModel {
    let app: AppModel
    let project: Project
    var transcript: Transcript?
    var selection: TurnSelection?
    var tab: WorkspaceTab = .transcripts
    /// Codes selected in the Codebook tab (several selected = merge).
    var selectedCodes: Set<NSManagedObjectID> = []
    /// Filter tab state.
    var filterCodes: Set<NSManagedObjectID> = [] {
        didSet { if filterCodes != oldValue { filterCombination = nil } }
    }
    var filterMatch: ExcerptQuery.Match = .any {
        didSet { filterCombination = nil }
    }
    var filterCoder: String? {
        didSet { filterCombination = nil }
    }
    /// A bar picked in the Filter overlap chart (an `OverlapCombination.id`):
    /// the excerpt list then shows only that combination's stretches.
    var filterCombination: String?
    var inspectorTab: InspectorTab = .selection
    /// The inspector stays closed until asked for: coding happens in the
    /// quick-code popover, and its Details button opens the inspector.
    var showInspector = false
    /// Bumped to ask the transcript view to show the quick-code popover for
    /// the current selection (Coding > Apply Code…, ⌘K).
    var quickCodeToken = 0
    /// A window showing one transcript only (no sidebar sections).
    let isSingleTranscript: Bool
    /// Keep the sentence being played in view while audio plays.
    var followsPlayback = true
    /// The playback slider is being dragged: the position (and the sentence
    /// marker) follow it, and the transcript scrolls to keep the marker in view.
    var isScrubbing = false
    /// A coding or note to scroll to and briefly flash.
    var focus: NSManagedObjectID?
    var focusToken = 0
    var highlightedCode: Code?
    var errorMessage: String?
    /// The alert title for `errorMessage`; nil means the generic one.
    var errorTitle: String?
    var showImport = false
    var showProjectSettings = false
    var editingTurn: SpeakerTurn?
    /// The New Code popover in the Codebook sidebar.
    var showNewCode = false
    /// The window's undo manager (set by the workspace root view), where coding
    /// edits register their inverse.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Another coder's coding waiting for confirmation before it's removed.
    var pendingRemoval: Coding?
    /// A disagreement resolution waiting for confirmation.
    var pendingResolve: PendingResolve?
    /// A transcript waiting for the user to confirm its deletion.
    var confirmingTranscriptDeletion: Transcript?
    /// A field in the Selection inspector to focus once it is on screen.
    var pendingFieldFocus: InspectorField?
    var fieldFocusToken = 0

    // Assistant state
    var runningGroups: [NSManagedObjectID: Task<Void, Never>] = [:]
    var runProgress: [NSManagedObjectID: (Int, Int)] = [:]
    var shownGroups: Set<NSManagedObjectID> = []
    @ObservationIgnored private(set) var index: CodeVectorIndex
    @ObservationIgnored private var cachedViewMode: (token: Int, mode: ViewMode)?
    private var indexTask: Task<Void, Never>?
    private var dirtyCodes: Set<NSManagedObjectID> = []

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

    // MARK: Commands

    /// Shows the Selection inspector and moves keyboard focus to a field in it.
    func focusInspectorField(_ field: InspectorField) {
        showInspector = true
        inspectorTab = .selection
        pendingFieldFocus = field
        fieldFocusToken &+= 1
    }

    /// Coding > Apply Code… (⌘K): the quick-code popover over the selection,
    /// or the inspector when no transcript is on screen.
    func requestQuickCode() {
        if tab == .transcripts, selection != nil, !showsSelectionInspector {
            quickCodeToken &+= 1
        } else {
            focusInspectorField(.applyCode)
        }
    }

    /// The inspector is open on the Selection panel, which has the same
    /// controls as the quick-code popover.
    var showsSelectionInspector: Bool { showInspector && inspectorTab == .selection }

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
            do { try await app.retime(t) } catch {
                errorTitle = "Couldn’t Improve Sentence Timing"
                errorMessage = error.localizedDescription
            }
        }
    }

    func seek(_ t: Transcript, to time: Double) {
        guard let url = app.audioURL(for: t) else { return }
        app.player.seek(url, key: audioKey(for: t), to: time)
    }

    func startNewCode() {
        tab = .codebook
        showNewCode = true
    }

    func deleteTranscript(_ t: Transcript) {
        let wasCurrent = transcript == t
        perform { try ProjectService($0).delete(t) }
        if wasCurrent {
            transcript = project.orderedTranscripts.first { !$0.isDeleted }
            selection = nil
        }
    }

    // MARK: Actions

    func displayName(_ coderID: String) -> String { app.identity.displayName(for: coderID) }

    /// A file dropped on the transcript list or empty workspace, waiting for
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

    /// Opens an excerpt in the transcript tab.
    func reveal(_ match: ExcerptMatch) {
        tab = .transcripts
        transcript = match.transcript
        selection = TurnSelection(turn: match.turn, range: match.range)
        inspectorTab = .selection
        focus = match.turn.objectID
        focusToken &+= 1
    }

    func reveal(_ object: NSManagedObject) {
        tab = .transcripts
        if let c = object as? Coding, let t = c.turn?.transcript {
            transcript = t
            selection = c.turn.map { TurnSelection(turn: $0, range: c.range) }
        } else if let n = object as? Note, let t = n.turn?.transcript {
            transcript = t
            selection = n.turn.map { TurnSelection(turn: $0, range: n.range) }
        }
        focus = object.objectID
        focusToken &+= 1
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
                self?.errorTitle = "Assistant Stopped Early"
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
        // Debounce: recompute changed codes shortly after edits settle.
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

/// A stable color per code, derived from its ID. Colors adapt to light and
/// dark appearance so swatches stay visible and highlighted transcript text
/// keeps enough contrast. Color is never the only cue: code names appear next
/// to swatches, and highlights carry the code names as tooltips and in the
/// Selection inspector.
enum CodeColor {
    static func color(for code: Code?) -> Color { Color(nsColor: nsColor(for: code)) }

    /// The swatch color: darker in light mode, lighter in dark mode.
    static func nsColor(for code: Code?) -> NSColor {
        guard let hue = hue(for: code) else { return .systemGray }
        return NSColor(name: nil) { appearance in
            isDark(appearance)
                ? NSColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 1)
                : NSColor(hue: hue, saturation: 0.7, brightness: 0.72, alpha: 1)
        }
    }

    /// A background tint for highlighted transcript text. `strength` runs from
    /// 0 (no tint) to 1 (the emphasized code). The alpha is capped lower in dark
    /// mode so white text on the tint stays above a 4.5:1 contrast ratio.
    static func highlight(for code: Code?, strength: Double) -> NSColor {
        let s = CGFloat(min(max(strength, 0), 1))
        guard let hue = hue(for: code) else { return NSColor.systemGray.withAlphaComponent(0.3 * s) }
        return NSColor(name: nil) { appearance in
            isDark(appearance)
                ? NSColor(hue: hue, saturation: 0.5, brightness: 0.95, alpha: 0.42 * s)
                : NSColor(hue: hue, saturation: 0.7, brightness: 0.72, alpha: 0.5 * s)
        }
    }

    private static func hue(for code: Code?) -> CGFloat? {
        guard let id = code?.id else { return nil }
        return CGFloat(CodePalette.hue(for: id))
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

/// The small color dot shown next to a code name. Decorative: the name next
/// to it carries the meaning, so VoiceOver skips it.
struct CodeSwatch: View {
    let code: Code?
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(CodeColor.color(for: code))
            .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A caution message: the symbol carries the orange tint, the text stays in a
/// readable label color (orange text on white falls below 3:1 contrast).
struct CautionLabel: View {
    let text: String
    var systemImage = "exclamationmark.triangle.fill"
    var tint: Color = .orange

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
