import GladeAssistant
import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

struct InspectorPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        @Bindable var model = model
        _ = model.app.changeToken
        let counts: [InspectorTab: Int] = [
            .review: ReviewQueue(model.ctx ?? dummyCtx).items(in: model.project).count,
            .disagreements: model.viewMode == .all ? DisagreementFinder.find(in: model.project).count : 0,
            .notices: model.ctx.map { NoticeFeed($0).notices(for: model.project).count } ?? 0,
        ]
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.inspectorTab.rawValue).font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if let n = counts[model.inspectorTab], n > 0 {
                            Text("\(n)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Group {
                        switch model.inspectorTab {
                        case .selection: SelectionPanel()
                        case .review: ReviewPanel()
                        case .notes: NotesPanel()
                        case .disagreements: DisagreementsPanel()
                        case .notices: NoticesPanel()
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // In the inspector's part of the window toolbar, so the switcher is
        // on the Liquid Glass layer like the other toolbar controls.
        .toolbar {
            ToolbarItem {
                InspectorTabBar(selection: $model.inspectorTab, counts: counts)
            }
        }
    }

    private var dummyCtx: EditContext {
        EditContext(controller: model.app.controller, context: model.app.controller.viewContext, coderID: "")
    }
}

/// The inspector's panel switcher: a native segmented control of symbols
/// (Liquid Glass on macOS 26 and later), with a count next to a symbol when
/// that panel has items waiting.
/// View > Inspector Panel (⌥⌘1–⌥⌘5) switches from the keyboard.
struct InspectorTabBar: View {
    @Binding var selection: InspectorTab
    let counts: [InspectorTab: Int]
    /// The window's display scale, so the count images stay sharp on a
    /// non-Retina second display.
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Picker("Inspector Panel", selection: $selection) {
            ForEach(InspectorTab.allCases) { tab in
                let count = counts[tab] ?? 0
                Self.segmentImage(tab.symbol, count: count, scale: displayScale)
                    .help("\(tab.rawValue)\(count > 0 ? " (\(count))" : "") ⌥⌘\(String(tab.shortcut.character))")
                    .accessibilityLabel(count > 0 ? "\(tab.rawValue), \(count)" : tab.rawValue)
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    /// A segment's symbol, with its count drawn into the same template image:
    /// segmented controls show one image per segment and drop symbols placed
    /// inside text, and a template image takes the control's colors in light,
    /// dark, and selected states.
    @MainActor static func segmentImage(_ symbol: String, count: Int, scale: CGFloat) -> Image {
        guard count > 0 else { return Image(systemName: symbol) }
        let content = HStack(spacing: 3) {
            Image(systemName: symbol)
            Text(count > 99 ? "99+" : "\(count)").monospacedDigit()
        }
        .font(.system(size: 13, weight: .regular))
        .foregroundStyle(.black)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        guard let image = renderer.nsImage else { return Image(systemName: symbol) }
        image.isTemplate = true
        return Image(nsImage: image)
    }
}

// MARK: - Selection

struct SelectionPanel: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var codeQuery = ""
    /// The Apply a Code row that Return applies; moved with ↑ and ↓.
    @State private var highlightedRow: Int?
    @State private var noteText = ""
    @State private var suggestions: [SuggestionService.Suggestion] = []
    @State private var suggesting = false
    @State private var suggestionError: String?
    @FocusState private var focusedField: InspectorField?

    var body: some View {
        if let sel = model.selection, !sel.turn.isDeleted {
            content(sel)
                .onChange(of: sel) {
                    suggestions = []
                    suggestionError = nil
                }
                .task(id: model.fieldFocusToken) {
                    guard let field = model.pendingFieldFocus else { return }
                    try? await Task.sleep(for: .milliseconds(60))
                    focusedField = field
                    model.pendingFieldFocus = nil
                }
        } else {
            ContentUnavailableView(
                "No Selection", systemImage: "text.cursor",
                description: Text("Select words in a speaker turn to code them or add a note. Click a highlight to select an existing excerpt."))
        }
    }

    @ViewBuilder private func content(_ sel: TurnSelection) -> some View {
        let overlapping = sel.turn.codings.filter {
            !$0.isDeleted && $0.code != nil && model.isVisible($0) && NSIntersectionRange($0.range, sel.range).length > 0
        }.sorted { ($0.code?.name ?? "") < ($1.code?.name ?? "") }
        let notes = sel.turn.notes.filter { !$0.isDeleted && model.isVisible($0) && NSIntersectionRange($0.range, sel.range).length > 0 }.sorted { $0.startOffset < $1.startOffset }

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(sel.turn.speakerLabel).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let t = sel.turn.transcript, let url = model.app.audioURL(for: t) {
                        let key = sel.turn.objectID.uriRepresentation().absoluteString
                        Button {
                            model.app.player.toggle(url, from: sel.turn.startTime, to: sel.turn.endTime, key: key)
                        } label: {
                            Label(
                                model.app.player.playingKey == key ? "Stop" : "Play Turn",
                                systemImage: model.app.player.playingKey == key ? "stop.fill" : "play.fill")
                        }
                        .controlSize(.small)
                        .help("Play this turn’s audio. The recording is only on this Mac (you uploaded this interview).")
                    }
                }
                Text("“\(sel.text)”").font(.callout).lineLimit(6).textSelection(.enabled)
            }

            if !overlapping.isEmpty {
                GroupBox("Codes on This Text") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(overlapping, id: \.objectID) { c in codingRow(c, sel: sel) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            GroupBox("Apply a Code") { applyCode(sel) }

            if model.assistantAvailable { suggestionsBox(sel) }

            GroupBox("Notes") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(notes, id: \.objectID) { NoteRow(note: $0) }
                    TextField("Add a note to this text…", text: $noteText, axis: .vertical).lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .note)
                    HStack {
                        Text("Notes are shared with all coders, never sent to a model, and not checked for identifiers.")
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("Add Note") {
                            let body = noteText
                            model.perform { try NoteService($0).create(on: sel.turn, range: sel.range, body: body) }
                            noteText = ""
                        }
                        .disabled(noteText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func codingRow(_ c: Coding, sel: TurnSelection) -> some View {
        HStack(spacing: 6) {
            CodeSwatch(code: c.code)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.code?.name ?? "?").font(.callout)
                Text(model.app.identity.displayName(for: c.coderID) + (c.range == sel.range ? " · this excerpt" : " · overlapping"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if c.range != sel.range {
                Button {
                    model.selection = TurnSelection(turn: sel.turn, range: c.range)
                } label: {
                    Label("Select This Excerpt", systemImage: "selection.pin.in.out")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless).help("Select the excerpt this code covers")
            }
            if c.isQueued {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    .help("In the review queue")
                    .accessibilityLabel("In the review queue")
            }
            Button {
                model.removeCoding(c)
            } label: {
                Label("Remove Coding", systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless).help("Remove this coding")
        }
    }

    @ViewBuilder private func applyCode(_ sel: TurnSelection) -> some View {
        let all = model.project.activeCodes
        let matches = codeQuery.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(codeQuery) }
        let mine = Set(sel.turn.codings(by: model.coderID, covering: sel.range).compactMap(\.code))
        let rows = Array(matches.prefix(40))
        let current = highlightedRow.flatMap { rows.indices.contains($0) ? $0 : nil }
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search or create a code", text: $codeQuery)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: .applyCode)
                .help("Type to find a code; ↑ and ↓ choose one, Return applies it or creates a new code (⌘K)")
                .onSubmit {
                    let target = current.map { rows[$0] } ?? rows.first
                    if let target, !mine.contains(target) { apply(target, sel) } else if matches.isEmpty { createAndApply(sel) }
                }
                .onKeyPress(.downArrow) {
                    guard !rows.isEmpty else { return .ignored }
                    highlightedRow = current.map { min($0 + 1, rows.count - 1) } ?? 0
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !rows.isEmpty else { return .ignored }
                    highlightedRow = max((current ?? 0) - 1, 0)
                    return .handled
                }
                .onChange(of: codeQuery) { highlightedRow = codeQuery.isEmpty ? nil : 0 }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.objectID) { i, code in
                            Button {
                                apply(code, sel)
                            } label: {
                                HStack {
                                    CodeSwatch(code: code)
                                    Text(code.name)
                                    Spacer()
                                    if mine.contains(code) {
                                        Image(systemName: "checkmark").foregroundStyle(.secondary)
                                            .accessibilityLabel("Applied")
                                    }
                                }
                                .padding(.vertical, 2)
                                .padding(.horizontal, 4)
                                .background(
                                    i == current ? Color.accentColor.opacity(0.18) : .clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(mine.contains(code))
                            .help(code.definition)
                            .accessibilityAddTraits(i == current ? .isSelected : [])
                            .id(code.objectID)
                        }
                    }
                }
                .onChange(of: current) { _, i in
                    if let i { proxy.scrollTo(rows[i].objectID) }
                }
            }
            .frame(maxHeight: 180)
            if !codeQuery.isEmpty, !all.contains(where: { $0.name.caseInsensitiveCompare(codeQuery) == .orderedSame }) {
                Button("Create and Apply “\(codeQuery)”") { createAndApply(sel) }
            }
        }
    }

    private func apply(_ code: Code, _ sel: TurnSelection) {
        model.applyCode(code, to: sel)
        codeQuery = ""
    }

    private func createAndApply(_ sel: TurnSelection) {
        let name = codeQuery
        model.createCode(named: name, andApplyTo: sel)
        codeQuery = ""
    }

    private func suggestionsBox(_ sel: TurnSelection) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if suggesting {
                    ProgressView("Asking the assistant…").controlSize(.small)
                } else if let suggestionError {
                    CautionLabel(suggestionError).font(.caption)
                }
                // A suggestion disappears once its code is applied.
                let applied = Set(sel.turn.codings(by: model.coderID, covering: sel.range).compactMap(\.code))
                ForEach(suggestions.filter { !applied.contains($0.code) }) { s in
                    HStack(alignment: .top) {
                        CodeSwatch(code: s.code).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.code.name).font(.callout.bold())
                            Text(s.reason).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Apply") { apply(s.code, sel) }
                    }
                }
                if !suggesting, suggestions.isEmpty, suggestionError == nil {
                    Text("The assistant suggests up to three codes from your codebook. Nothing is applied until you choose.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack {
                Text("Suggestions")
                Spacer()
                Button("Suggest Codes") { suggest(sel) }.disabled(suggesting).controlSize(.small)
            }
        }
    }

    private func suggest(_ sel: TurnSelection) {
        suggesting = true
        suggestionError = nil
        suggestions = []
        let svc = SuggestionService(provider: model.app.provider, index: model.index)
        Task {
            do {
                let applied = Set(sel.turn.codings(by: model.coderID, covering: sel.range).compactMap(\.code))
                suggestions = try await svc.suggest(turn: sel.turn, range: sel.range, excluding: applied)
                if suggestions.isEmpty { suggestionError = "No shortlisted code fits this passage well." }
            } catch {
                suggestionError = error.localizedDescription
            }
            suggesting = false
        }
    }
}

struct NoteRow: View {
    @Environment(WorkspaceModel.self) private var model
    let note: Note
    @State private var editing = false
    @State private var text = ""
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if editing {
                TextField("Note", text: $text, axis: .vertical).lineLimit(1...6).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                    Spacer()
                    Button("Cancel") { editing = false }
                    Button("Save") {
                        let t = text
                        model.perform { try NoteService($0).edit(note, body: t) }
                        editing = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .controlSize(.small)
            } else {
                Text(note.body).font(.callout)
                HStack {
                    Text(byline).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit") {
                        text = note.body
                        editing = true
                    }
                    .buttonStyle(.borderless).controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .confirmationDialog("Delete This Note?", isPresented: $confirmDelete) {
            Button("Delete Note", role: .destructive) {
                model.perform { try NoteService($0).remove(note) }
                editing = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The note is removed for every coder on this project.")
        }
    }

    private var byline: String {
        var s = model.app.identity.displayName(for: note.authorCoderID)
        if note.lastEditedByCoderID != note.authorCoderID, !note.lastEditedByCoderID.isEmpty {
            s += " · edited by \(model.app.identity.displayName(for: note.lastEditedByCoderID))"
        }
        if let d = note.lastEditedAt { s += " · " + d.formatted(.relative(presentation: .named)) }
        if note.needsReanchor { s += " · needs placing again" }
        return s
    }
}

// MARK: - Review queue (G11)

struct ReviewPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        guard let ctx = model.ctx else { return AnyView(ProgressView()) }
        let groups = ReviewQueue(ctx).groups(in: model.project)
        if groups.isEmpty {
            return AnyView(
                ContentUnavailableView(
                    "Nothing to Review", systemImage: "checkmark.circle",
                    description: Text("When you narrow or rewrite a code’s definition, every coding it affects appears here for review.")))
        }
        return AnyView(
            VStack(alignment: .leading, spacing: 16) {
                ForEach(groups) { group in ReviewGroupView(group: group) }
            })
    }
}

struct ReviewGroupView: View {
    @Environment(WorkspaceModel.self) private var model
    let group: ReviewQueue.Group

    var body: some View {
        let running = model.runningGroups[group.id] != nil
        let progress = model.runProgress[group.id]
        let suggested = group.items.filter { ReviewQueue.currentSuggestion(for: $0) != nil }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                CodeSwatch(code: group.code, size: 10)
                Text(group.code.name).font(.headline)
                Text("\(group.items.count)").font(.caption).padding(.horizontal, 5)
                    .background(.orange.opacity(0.25), in: Capsule())
                    .accessibilityLabel("\(group.items.count) to review")
                Spacer()
            }
            if let change = group.latestChange {
                Text("Changed by \(model.app.identity.displayName(for: change.authorCoderID)) \(change.createdAt?.formatted(.relative(presentation: .named)) ?? "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            DefinitionDiff(old: group.latestChange?.oldDefinition, new: group.code.definition)

            HStack {
                if running {
                    ProgressView(value: Double(progress?.0 ?? 0), total: Double(max(progress?.1 ?? 1, 1)))
                        .frame(maxWidth: 120)
                        .accessibilityLabel("Assistant progress")
                    Text("\(progress?.0 ?? 0)/\(progress?.1 ?? group.items.count)").font(.caption).monospacedDigit()
                    Button("Cancel") { model.cancelAssistant(for: group) }
                } else if model.assistantAvailable {
                    Button {
                        model.askAssistant(for: group)
                    } label: {
                        Label("Ask Assistant", systemImage: "sparkles")
                    }
                    .disabled(suggested == group.items.count)
                    .help("Adds a suggestion to each item. You decide every item.")
                }
                Spacer()
                Button("Apply Suggestions") {
                    model.perform { try ReviewQueue($0).applySuggestions(in: group) }
                }
                .disabled(suggested == 0 || running || !model.shownGroups.contains(group.id))
                .help("Keeps “still fits”, changes “no longer fits” with a suggested code, and leaves the rest in the queue.")
            }
            .controlSize(.small)

            ForEach(group.items, id: \.objectID) { coding in
                ReviewItemView(coding: coding, group: group)
            }
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .onAppear { model.shownGroups.insert(group.id) }
    }
}

struct DefinitionDiff: View {
    let old: String?
    let new: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let old {
                Text("\(Text("Before: ").bold())\(Text(old).strikethrough())").font(.caption).foregroundStyle(.secondary)
            }
            Text("\(Text("Now: ").bold())\(new)").font(.caption)
        }
    }
}

struct ReviewItemView: View {
    @Environment(WorkspaceModel.self) private var model
    let coding: Coding
    let group: ReviewQueue.Group

    var body: some View {
        let suggestion = ReviewQueue.currentSuggestion(for: coding)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                model.reveal(coding)
            } label: {
                Text("“\(coding.quotedText)”").font(.callout).lineLimit(4).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .help("Show in transcript")
            Text("\(coding.turn?.transcript?.title ?? "") · \(model.app.identity.displayName(for: coding.coderID))")
                .font(.caption2).foregroundStyle(.secondary)
            if coding.seenRevision + 1 < group.code.definitionRevision,
                let old = RedefinitionService.definition(of: group.code, atRevision: coding.seenRevision)
            {
                Text("Last reviewed against: \(old)").font(.caption2).foregroundStyle(.secondary)
            }
            if let s = suggestion { SuggestionBadge(proposal: s, project: model.project) }
            HStack {
                Button("Keep") { model.perform { try ReviewQueue($0).decide(coding, .keep) } }
                Menu("Change To") {
                    if let id = suggestion?.suggestedCodeID, let target = model.project.code(id: id) {
                        Button("\(target.name) (suggested)") { model.changeCode(coding, to: target) }
                        Divider()
                    }
                    ForEach(model.project.activeCodes.filter { $0 != group.code }, id: \.objectID) { target in
                        Button(target.name) { model.changeCode(coding, to: target) }
                    }
                }
                .fixedSize()
                Button("Remove", role: .destructive) { model.removeCoding(coding) }
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct SuggestionBadge: View {
    let proposal: Proposal
    let project: Project

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.bold())
                if !proposal.reason.isEmpty { Text(proposal.reason).font(.caption) }
            }
        }
        .padding(6)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
    }

    private var title: String {
        switch proposal.verdict {
        case .stillFits: "Assistant: still fits"
        case .noLongerFits:
            if let c = project.code(id: proposal.suggestedCodeID) { "Assistant: no longer fits — try \(c.name)" } else {
                "Assistant: no longer fits"
            }
        case .modelDeclined: "Model declined — please decide"
        }
    }
    private var icon: String {
        switch proposal.verdict {
        case .stillFits: "checkmark.circle"
        case .noLongerFits: "arrow.triangle.swap"
        case .modelDeclined: "questionmark.circle"
        }
    }
    private var color: Color {
        switch proposal.verdict {
        case .stillFits: .green
        case .noLongerFits: .orange
        case .modelDeclined: .gray
        }
    }
}
