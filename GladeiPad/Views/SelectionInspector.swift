import GladeAssistant
import GladeCodebook
import GladeStore
import SwiftUI

/// The inspector's Selection panel: codes and notes on the selected text,
/// apply or create a code, and assistant suggestions (G1, G6, G12, G14).
struct SelectionInspector: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var codeQuery = ""
    @State private var noteText = ""
    @State private var suggestions: [SuggestionService.Suggestion] = []
    @State private var suggesting = false
    @State private var suggestionError: String?
    @FocusState private var noteFieldFocused: Bool
    @FocusState private var codeFieldFocused: Bool

    var body: some View {
        _ = model.app.changeToken
        return Group {
            if let sel = model.selection, !sel.turn.isDeleted, sel.range.length > 0 {
                content(sel)
                    .onChange(of: sel) {
                        suggestions = []
                        suggestionError = nil
                        codeQuery = ""
                    }
            } else {
                ContentUnavailableView(
                    "No Selection", systemImage: "text.cursor",
                    description: Text(
                        "Touch and hold or double-tap words in a speaker turn, then drag the handles to select text. Tap a highlight to select an existing excerpt."
                    ))
            }
        }
    }

    @ViewBuilder private func content(_ sel: TurnSelection) -> some View {
        let overlapping = sel.turn.codings.filter {
            !$0.isDeleted && $0.code != nil && model.isVisible($0) && NSIntersectionRange($0.range, sel.range).length > 0
        }.sorted { ($0.code?.name ?? "") < ($1.code?.name ?? "") }
        let notes = sel.turn.notes.filter {
            !$0.isDeleted && model.isVisible($0) && NSIntersectionRange($0.range, sel.range).length > 0
        }.sorted { $0.startOffset < $1.startOffset }

        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(sel.turn.speakerLabel).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("“\(sel.text)”").font(.callout).lineLimit(8).textSelection(.enabled)
                }
                .padding(.vertical, 2)
                if let t = sel.turn.transcript, sel.turn.endTime > 0, let url = model.app.audioURL(for: t) {
                    let key = "turn-\(sel.turn.objectID.uriRepresentation().absoluteString)"
                    let playing = model.app.player.playingKey == key
                    Button {
                        model.app.player.toggle(url, from: sel.turn.startTime, to: sel.turn.endTime, key: key)
                    } label: {
                        Label(
                            playing ? "Stop" : "Play Turn (\(TranscriptDocument.timestamp(sel.turn.startTime)))",
                            systemImage: playing ? "stop.fill" : "play.fill")
                    }
                }
                Button {
                    model.editingTurn = sel.turn
                } label: {
                    Label("Edit Turn Text…", systemImage: "pencil")
                }
            } header: {
                Text("Selected Text")
            } footer: {
                if let t = sel.turn.transcript, model.app.audioURL(for: t) != nil {
                    Text("You uploaded this interview, so its recording is on \(DeviceNoun.this). Other coders can’t play it.")
                }
            }

            if !overlapping.isEmpty {
                Section("Codes on This Text") {
                    ForEach(overlapping, id: \.objectID) { c in codingRow(c, sel: sel) }
                }
            }

            applyCodeSection(sel)

            if model.assistantAvailable { suggestionsSection(sel) }

            Section {
                ForEach(notes, id: \.objectID) { NoteRow(note: $0) }
                TextField("Add a note to this text…", text: $noteText, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($noteFieldFocused)
                Button {
                    let body = noteText
                    model.perform { _ = try NoteService($0).create(on: sel.turn, range: sel.range, body: body) }
                    noteText = ""
                    noteFieldFocused = false
                } label: {
                    Label("Add Note", systemImage: "note.text.badge.plus")
                }
                .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Notes")
            } footer: {
                Text("Notes are shared with all coders, never sent to a model, and not checked for identifiers.")
            }
        }
        .listStyle(.insetGrouped)
        .onChange(of: model.focusNoteField, initial: true) {
            if model.focusNoteField {
                noteFieldFocused = true
                model.focusNoteField = false
            }
        }
        .onChange(of: model.focusCodeField, initial: true) {
            if model.focusCodeField {
                codeFieldFocused = true
                model.focusCodeField = false
            }
        }
    }

    private func codingRow(_ c: Coding, sel: TurnSelection) -> some View {
        HStack(spacing: 10) {
            CodeSwatch(code: c.code)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.code?.name ?? "?")
                Text(model.displayName(c.coderID) + (c.range == sel.range ? " · this excerpt" : " · overlapping"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if c.isQueued {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("In the review queue")
            }
            if c.range != sel.range {
                Button {
                    model.selection = TurnSelection(turn: sel.turn, range: c.range)
                } label: {
                    Label("Select This Excerpt", systemImage: "text.viewfinder")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .hoverEffect()
            }
            Button(role: .destructive) {
                model.removeCoding(c)
            } label: {
                Label("Remove Coding", systemImage: "minus.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.red)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .hoverEffect()
        }
        .contextMenu {
            if c.range != sel.range {
                Button("Select This Excerpt", systemImage: "text.viewfinder") {
                    model.selection = TurnSelection(turn: sel.turn, range: c.range)
                }
            }
            Button("Remove Coding", systemImage: "minus.circle", role: .destructive) {
                model.removeCoding(c)
            }
        }
        .swipeActions {
            Button("Remove", role: .destructive) { model.removeCoding(c) }
        }
    }

    @ViewBuilder private func applyCodeSection(_ sel: TurnSelection) -> some View {
        let all = model.project.activeCodes
        let matches = codeQuery.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(codeQuery) }
        let mine = Set(sel.turn.codings(by: model.coderID, covering: sel.range).compactMap(\.code))
        let exact = all.contains { $0.name.caseInsensitiveCompare(codeQuery.trimmingCharacters(in: .whitespaces)) == .orderedSame }
        Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search or create a code", text: $codeQuery)
                    .focused($codeFieldFocused)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .onSubmit {
                        if let first = matches.first, !mine.contains(first) {
                            apply(first, sel)
                        } else if matches.isEmpty, !codeQuery.isEmpty {
                            createAndApply(sel)
                        }
                    }
            }
            if !codeQuery.trimmingCharacters(in: .whitespaces).isEmpty, !exact {
                Button {
                    createAndApply(sel)
                } label: {
                    Label("Create and Apply “\(codeQuery)”", systemImage: "plus.circle")
                }
            }
            ForEach(matches.prefix(codeQuery.isEmpty ? 8 : 30), id: \.objectID) { code in
                Button {
                    apply(code, sel)
                } label: {
                    HStack {
                        CodeSwatch(code: code)
                        Text(code.name).foregroundStyle(.primary)
                        Spacer()
                        if mine.contains(code) {
                            Image(systemName: "checkmark").foregroundStyle(.secondary)
                                .accessibilityLabel("Applied")
                        }
                    }
                    .contentShape(Rectangle())
                }
                .tint(.primary)
                .disabled(mine.contains(code))
                .accessibilityHint(code.definition)
            }
        } header: {
            Text("Apply a Code")
        } footer: {
            if codeQuery.isEmpty, all.count > 8 { Text("Type to search all \(all.count) codes.") }
        }
    }

    private func apply(_ code: Code, _ sel: TurnSelection) {
        model.applyCode(code, to: sel)
        codeQuery = ""
    }

    private func createAndApply(_ sel: TurnSelection) {
        let name = codeQuery.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        model.createCode(named: name, andApplyTo: sel)
        codeQuery = ""
    }

    private func suggestionsSection(_ sel: TurnSelection) -> some View {
        Section {
            Button {
                suggest(sel)
            } label: {
                Label("Suggest Codes", systemImage: "sparkles")
            }
            .disabled(suggesting)
            if suggesting {
                HStack {
                    ProgressView()
                    Text("Asking the assistant…").foregroundStyle(.secondary)
                }
            } else if let suggestionError {
                CautionLabel(suggestionError).font(.callout)
            }
            // A suggestion disappears once its code is applied.
            ForEach(suggestions.filter { s in
                !sel.turn.codings(by: model.coderID, covering: sel.range).contains { $0.code == s.code }
            }) { s in
                HStack(alignment: .top) {
                    CodeSwatch(code: s.code).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.code.name).bold()
                        Text(s.reason).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Apply") { apply(s.code, sel) }.buttonStyle(.bordered)
                }
            }
        } header: {
            Text("Suggestions")
        } footer: {
            Text("The assistant suggests up to three codes from your codebook. Nothing is applied until you choose.")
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

/// One note with inline edit and delete (G14).
struct NoteRow: View {
    @Environment(WorkspaceModel.self) private var model
    let note: Note
    @State private var editing = false
    @State private var text = ""
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editing {
                TextField("Note", text: $text, axis: .vertical).lineLimit(1...8)
                    .textFieldStyle(.roundedBorder)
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
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .buttonStyle(.bordered)
            } else {
                HStack(alignment: .top) {
                    Image(systemName: "note.text").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(note.body)
                }
                HStack {
                    Text(byline).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit") {
                        text = note.body
                        editing = true
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Delete This Note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Note", role: .destructive) {
                model.perform { try NoteService($0).remove(note) }
                editing = false
            }
        } message: {
            Text("The note is removed for every coder on this project.")
        }
    }

    private var byline: String {
        var s = model.displayName(note.authorCoderID)
        if note.lastEditedByCoderID != note.authorCoderID, !note.lastEditedByCoderID.isEmpty {
            s += " · edited by \(model.displayName(note.lastEditedByCoderID))"
        }
        if let d = note.lastEditedAt { s += " · " + d.formatted(.relative(presentation: .named)) }
        if note.needsReanchor { s += " · needs placing again" }
        return s
    }
}
