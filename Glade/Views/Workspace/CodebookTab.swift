import CoreData
import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

// MARK: - Sidebar: transcripts tab

struct TranscriptListSidebar: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        _ = model.app.changeToken
        let transcripts = model.project.orderedTranscripts.filter { !$0.isDeleted }
        let selection = Binding<NSManagedObjectID?>(
            get: { model.transcript?.objectID },
            set: { id in
                guard let id, let t = transcripts.first(where: { $0.objectID == id }), t != model.transcript else { return }
                model.transcript = t
                model.selection = nil
            })
        return VStack(spacing: 0) {
            List(selection: selection) {
                Section("Transcripts") {
                    ForEach(transcripts, id: \.objectID) { t in
                        let audio = model.app.hasAudio(t)
                        Label {
                            HStack {
                                Text(t.title).lineLimit(1)
                                Spacer()
                                Text("\(t.turns.count)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        } icon: {
                            Image(systemName: audio ? "waveform" : "doc.text")
                        }
                        .help("\(t.title): \(t.turns.count) turns\(audio ? ", recording on this Mac" : ""). Double-click to open in a new window.")
                        .accessibilityLabel("\(t.title), \(t.turns.count) turns")
                        .tag(t.objectID)
                    }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: NSManagedObjectID.self) { ids in
                if let t = transcripts.first(where: { $0.objectID == ids.first }) {
                    Button("Open in New Window") { open(t) }
                    if model.app.hasAudio(t) {
                        Button(model.app.recordingWords(for: t) == nil ? "Improve Sentence Timing" : "Re-time from Recording") {
                            model.retime(t)
                        }
                        .disabled(model.app.retiming.contains(t.objectID) || !model.app.assets.isReady)
                    }
                    Divider()
                    Button("Delete Transcript…", role: .destructive) {
                        model.confirmingTranscriptDeletion = t
                    }
                }
            } primaryAction: { ids in
                if let t = transcripts.first(where: { $0.objectID == ids.first }) { open(t) }
            }
            .overlay {
                if transcripts.isEmpty {
                    Text("No transcripts yet")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .onDeleteCommand {
                if let t = model.transcript { model.confirmingTranscriptDeletion = t }
            }
            // Drop a recording or .txt transcript here to import it.
            .dropDestination(for: URL.self) { urls, _ in
                if let url = urls.first { model.importDropped(url) }
            }
            .safeAreaBar(edge: .bottom) {
                SidebarBottomBar(
                    addTitle: "Import Interview…",
                    addHelp: model.app.assets.isReady
                        ? "Import a recording or a text transcript (⇧⌘I)" : ImportHelp.assetsPending,
                    addDisabled: !model.app.assets.isReady, add: { model.showImport = true }
                ) {
                    Text("\(transcripts.count) transcript\(transcripts.count == 1 ? "" : "s")")
                }
            }
        }
    }

    private func open(_ t: Transcript) {
        if let id = model.windowID(for: t) { openWindow(id: "transcript", value: id) }
    }
}

// MARK: - Sidebar: codebook tab

/// The codebook as a list. Selecting a code shows its detail and excerpts;
/// selecting several offers to merge them (G10).
struct CodeListSidebar: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var search = ""

    var body: some View {
        @Bindable var model = model
        _ = model.app.changeToken
        let all = model.project.activeCodes
        let codes = all.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.definition.localizedCaseInsensitiveContains(search)
        }
        return VStack(spacing: 0) {
            List(selection: $model.selectedCodes) {
                Section(search.isEmpty ? "Codes" : "Matching Codes") {
                    ForEach(codes, id: \.objectID) { code in
                        CodeListRow(code: code).tag(code.objectID)
                    }
                }
                RecentMergesSection()
            }
            .listStyle(.sidebar)
            .overlay {
                if codes.isEmpty {
                    Text(all.isEmpty ? "No codes yet" : "No matching codes")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .safeAreaBar(edge: .bottom) {
                SidebarBottomBar(addTitle: "New Code…", addHelp: "Add a code to the codebook (⌥⌘N)", add: { model.showNewCode = true }) {
                    Text("\(all.count) code\(all.count == 1 ? "" : "s")")
                }
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Filter Codes")
    }
}

/// The New Code sheet (Coding > New Code…, or New Code… in the Codebook).
struct NewCodeForm: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var name = ""
    @State private var definition = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let duplicate = model.project.activeCodes.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        VStack(alignment: .leading, spacing: 10) {
            Text("New Code").font(.headline)
            TextField("Name", text: $name, prompt: Text("Name"))
                .focused($nameFocused)
            TextField("Definition", text: $definition, prompt: Text("Definition (optional)"), axis: .vertical)
                .lineLimit(3...6)
            if duplicate {
                CautionLabel("A code with this name already exists.").font(.caption)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.showNewCode = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add Code") { add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || duplicate)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 380)
        .onAppear { nameFocused = true }
    }

    private func add() {
        var created: Code?
        model.perform {
            created = try RedefinitionService($0).createCode(name: name, definition: definition, in: model.project)
        }
        if let created { model.selectedCodes = [created.objectID] }
        model.showNewCode = false
    }
}

struct CodeListRow: View {
    @Environment(WorkspaceModel.self) private var model
    let code: Code

    var body: some View {
        let queued = code.codings.filter(\.isQueued).count
        let visible = code.codings.filter { model.isVisible($0) }.count
        HStack(spacing: 8) {
            CodeSwatch(code: code, size: 10)
            Text(code.name).lineLimit(1)
            Spacer()
            if queued > 0 {
                Label("\(queued)", systemImage: "exclamationmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .help("\(queued) codings to review after a definition change")
            }
            Text("\(visible)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .help("\(visible) codings shown")
        }
        .help(code.definition.isEmpty ? code.name : code.definition)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(code.name)
        .accessibilityValue("\(visible) codings" + (queued > 0 ? ", \(queued) to review" : ""))
        .contextMenu {
            Button("Show in Transcript") {
                model.highlightedCode = code
                model.tab = .transcripts
            }
            Button("Filter by This Code") {
                model.filterCodes = [code.objectID]
                model.tab = .filter
            }
            Divider()
            Menu("Merge Into") {
                ForEach(model.project.activeCodes.filter { $0 != code }, id: \.objectID) { target in
                    Button(target.name) { model.merge([code], into: target) }
                }
            }
        }
    }
}

struct RecentMergesSection: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        let merges = model.project.changes.filter { $0.kind == .merge && !$0.undone }
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }.prefix(5)
        if !merges.isEmpty {
            Section("Recent Merges") {
                ForEach(Array(merges), id: \.objectID) { change in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(description(change)).font(.caption).lineLimit(2)
                            Text(change.createdAt?.formatted(.relative(presentation: .named)) ?? "")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Undo") { model.undoMerge(change) }
                            .buttonStyle(.borderless)
                            .help("Undo this merge and restore the codings it changed")
                    }
                }
            }
        }
    }

    private func description(_ change: CodebookChange) -> String {
        let target = model.project.code(id: change.codeID)?.name ?? "?"
        let payload = change.undoPayload.flatMap { try? JSONDecoder().decode(MergeUndoPayload.self, from: $0) }
        let sources = payload?.sourceCodeIDs.compactMap { model.project.code(id: $0)?.name } ?? []
        return "\(sources.joined(separator: ", ")) → \(target)"
    }
}

// MARK: - Detail: codebook tab

struct CodebookDetail: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        let moc = model.app.controller.viewContext
        let codes = model.selectedCodes.compactMap { try? moc.existingObject(with: $0) as? Code }
            .filter { !$0.isDeleted && !$0.isMerged }
        if codes.count > 1 {
            return AnyView(MergePanel(codes: codes))
        } else if let code = codes.first {
            return AnyView(CodeDetailView(code: code).id(code.objectID))
        }
        return AnyView(
            ContentUnavailableView(
                "Select a Code", systemImage: "books.vertical",
                description: Text("Choose a code to see its definition and every excerpt it’s applied to. Command-click several codes to merge them.")))
    }
}

struct CodeDetailView: View {
    @Environment(WorkspaceModel.self) private var model
    let code: Code
    @State private var name = ""
    @State private var definition = ""
    @State private var clarificationOnly = false
    @FocusState private var focused: Field?

    private enum Field { case name, definition }

    var body: some View {
        let matches = ExcerptQuery(codes: [code]).run(in: model.project) { model.isVisible($0) }
        let queued = code.codings.filter(\.isQueued).count
        let coders = Set(code.codings.map(\.coderID))
        let dirty = name != code.name || definition != code.definition
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    CodeSwatch(code: code, size: 14)
                    TextField("Code Name", text: $name).font(.title2.bold()).textFieldStyle(.plain)
                        .focused($focused, equals: .name)
                        .onSubmit(commitName)
                        .help("Click to rename this code")
                }
                HStack(spacing: 16) {
                    Label("\(matches.count) excerpts", systemImage: "text.quote")
                    Label("\(coders.count) coder\(coders.count == 1 ? "" : "s")", systemImage: "person.2")
                    Label("Revision \(code.definitionRevision)", systemImage: "clock.arrow.circlepath")
                    if queued > 0 {
                        Button {
                            model.inspectorTab = .review
                            model.showInspector = true
                        } label: {
                            Label {
                                Text("\(queued) to review")
                            } icon: {
                                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                            }
                        }
                        .buttonStyle(.link)
                        .help("Show the review queue in the inspector")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Definition").font(.headline)
                    TextEditor(text: $definition)
                        .focused($focused, equals: .definition)
                        .font(.body)
                        .frame(minHeight: 70, maxHeight: 160)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
                    HStack {
                        Toggle("Clarification only", isOn: $clarificationOnly)
                            .help("Save the wording without putting codings in the review queue (for example a typo fix).")
                        Spacer()
                        // Edits save when you leave the field; a definition
                        // change can't be undone, so Revert stays until then.
                        Button("Revert") { load() }.disabled(!dirty)
                            .help("Discard the changes you haven’t left the field for yet")
                    }
                    if dirty, !clarificationOnly, definition != code.definition, !code.codings.isEmpty {
                        Text("When you leave this field, this code’s \(code.codings.count) codings go to the review queue.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Button {
                        model.highlightedCode = code
                        model.tab = .transcripts
                    } label: {
                        Label("Show in Transcript", systemImage: "highlighter")
                    }
                    Button {
                        model.filterCodes = [code.objectID]
                        model.tab = .filter
                    } label: {
                        Label("Filter by This Code", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    Menu {
                        ForEach(model.project.activeCodes.filter { $0 != code }, id: \.objectID) { target in
                            Button(target.name) {
                                model.merge([code], into: target)
                                model.selectedCodes = [target.objectID]
                            }
                        }
                    } label: {
                        Label("Merge Into", systemImage: "arrow.triangle.merge")
                    }
                    .fixedSize()
                    .help("Relabel every coding of this code with another code. You can undo it from Recent Merges.")
                }

                Divider()
                ExcerptList(matches: matches, emptyText: "No excerpts with this code yet\(model.viewMode == .individual ? " in your codings" : "").")
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .onAppear(perform: load)
        .onChange(of: focused) { old, _ in
            if old == .name { commitName() }
            if old == .definition { commitDefinition() }
        }
        // Choosing another code (or tab) keeps what was typed.
        .onDisappear {
            commitName()
            commitDefinition()
        }
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !code.isDeleted, !trimmed.isEmpty, trimmed != code.name else { return }
        model.renameCode(code, to: trimmed)
    }

    private func commitDefinition() {
        guard !code.isDeleted, definition != code.definition else { return }
        let clarify = clarificationOnly
        let newDefinition = definition
        model.perform { try RedefinitionService($0).redefine(code, to: newDefinition, clarificationOnly: clarify) }
        clarificationOnly = false
    }

    private func load() {
        name = code.name
        definition = code.definition
        clarificationOnly = false
    }

}

struct MergePanel: View {
    @Environment(WorkspaceModel.self) private var model
    let codes: [Code]
    @State private var target: Code?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Merge \(codes.count) Codes").font(.title2.bold())
            Text("Every coding of the merged codes is relabeled in one step. Nothing goes to the review queue, and you can undo it from Recent Merges.")
                .foregroundStyle(.secondary)
            ForEach(codes, id: \.objectID) { c in
                HStack {
                    CodeSwatch(code: c, size: 10)
                    Text(c.name)
                    Text("\(c.codings.count) codings").foregroundStyle(.secondary)
                }
            }
            Picker("Merge into", selection: $target) {
                Text("Choose a Code").tag(Code?.none)
                ForEach(codes, id: \.objectID) { Text($0.name).tag(Optional($0)) }
            }
            .frame(maxWidth: 320)
            Button(target.map { "Merge into \($0.name)" } ?? "Merge") {
                guard let target else { return }
                let sources = codes.filter { $0 != target }
                model.merge(sources, into: target)
                model.selectedCodes = [target.objectID]
            }
            .buttonStyle(.borderedProminent)
            .disabled(target == nil)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Excerpts (shared by Codebook and Filter)

struct ExcerptList: View {
    @Environment(WorkspaceModel.self) private var model
    let matches: [ExcerptMatch]
    let emptyText: String

    var body: some View {
        let grouped = Dictionary(grouping: matches) { $0.transcript?.objectID }
        let transcripts = model.project.orderedTranscripts.filter { grouped[$0.objectID] != nil }
        VStack(alignment: .leading, spacing: 16) {
            if matches.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            }
            ForEach(transcripts, id: \.objectID) { t in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(t.title) · \(grouped[t.objectID]!.count)")
                        .font(.subheadline.bold()).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(grouped[t.objectID]!) { ExcerptRow(match: $0) }
                }
            }
        }
    }
}

struct ExcerptRow: View {
    @Environment(WorkspaceModel.self) private var model
    let match: ExcerptMatch

    var body: some View {
        let notes = match.turn.notes.filter { !$0.isDeleted && NSIntersectionRange($0.range, match.range).length > 0 }
        Button {
            model.reveal(match)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("“\(match.text)”").font(.body).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    Text(match.turn.speakerLabel).foregroundStyle(.secondary)
                    ForEach(match.codes, id: \.objectID) { c in
                        HStack(spacing: 4) {
                            CodeSwatch(code: c, size: 7)
                            Text(c.name)
                        }
                    }
                    Spacer()
                    if !notes.isEmpty {
                        Label {
                            Text("\(notes.count)")
                        } icon: {
                            Image(systemName: "note.text").foregroundStyle(.orange)
                        }
                        .help(notes.map(\.body).joined(separator: "\n"))
                        .accessibilityLabel("\(notes.count) note\(notes.count == 1 ? "" : "s")")
                    }
                    Text(match.coderIDs.map { model.app.identity.displayName(for: $0) }.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show in transcript")
        .accessibilityHint("Shows this excerpt in the transcript")
        // Drag the quote into a memo or another app.
        .draggable(quote)
        .contextMenu {
            Button("Show in Transcript", systemImage: "text.viewfinder") { model.reveal(match) }
            Button("Copy Quote", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(quote, forType: .string)
            }
        }
    }

    /// The quote with where it came from, for dragging and copying.
    private var quote: String {
        "“\(match.text)” — \(match.turn.speakerLabel), \(match.turn.transcript?.title ?? "")"
    }
}
