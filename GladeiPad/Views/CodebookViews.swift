import Charts
import CoreData
import GladeCodebook
import GladeStore
import SwiftUI

// MARK: - Codebook list

/// The shared codebook: every active code with its color, counts, and review
/// badge. Tapping a code opens its detail page (G1, G10, G11).
struct CodebookPanel: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var search = ""

    var body: some View {
        _ = model.app.changeToken
        let codes = model.project.activeCodes.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                || $0.definition.localizedCaseInsensitiveContains(search)
        }
        return List {
            Section {
                ForEach(codes, id: \.objectID) { code in
                    NavigationLink(value: SidebarRoute.code(code.objectID)) {
                        CodeRowLabel(code: code)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            model.highlightedCode = model.highlightedCode == code ? nil : code
                        } label: {
                            Label(model.highlightedCode == code ? "Stop Highlighting" : "Highlight", systemImage: "highlighter")
                        }
                        .tint(.indigo)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            filter(by: code)
                        } label: {
                            Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button(
                            model.highlightedCode == code ? "Stop Highlighting" : "Highlight in Transcript",
                            systemImage: "highlighter"
                        ) {
                            model.highlightedCode = model.highlightedCode == code ? nil : code
                        }
                        Button("Filter by This Code", systemImage: "line.3.horizontal.decrease.circle") {
                            filter(by: code)
                        }
                    }
                }
            } header: {
                Text("\(model.project.activeCodes.count) Codes")
            } footer: {
                Text(model.viewMode == .all ? "Counts include every coder." : "Counts show your codings. Switch to All to include everyone’s.")
            }
            RecentMergesSection()
        }
        .listStyle(.insetGrouped)
        .overlay {
            if codes.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView {
                        Label("No Codes", systemImage: "books.vertical")
                    } description: {
                        Text("Add a code here, or select text in a transcript and create one from the inspector.")
                    } actions: {
                        Button("New Code…") { model.showNewCode = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter Codes")
        .navigationTitle("Codebook")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showNewCode = true
                } label: {
                    Label("New Code", systemImage: "plus")
                }
            }
        }
    }

    private func filter(by code: Code) {
        model.filterCodes = [code]
        model.sidebarPath = [.panel(.filter)]
    }
}

struct CodeRowLabel: View {
    @Environment(WorkspaceModel.self) private var model
    let code: Code

    var body: some View {
        let queued = code.codings.filter(\.isQueued).count
        let visible = code.codings.filter { !$0.isDeleted && model.isVisible($0) }.count
        HStack(spacing: 10) {
            CodeSwatch(code: code, size: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(code.name).lineLimit(1)
                if !code.definition.isEmpty {
                    Text(code.definition).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if model.highlightedCode == code {
                Image(systemName: "highlighter").foregroundStyle(.secondary)
                    .accessibilityLabel("Highlighted in transcript")
            }
            if queued > 0 {
                // Primary text on a tinted capsule: readable in light and dark
                // (white on orange is about 2:1).
                Text("\(queued)")
                    .font(.caption2.bold()).foregroundStyle(.primary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.orange.opacity(0.25), in: Capsule())
                    .accessibilityLabel("\(queued) codings to review")
            }
            Text("\(visible)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityLabel("\(visible) codings")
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.describe(change, in: model.project)).lineLimit(2)
                            Text(change.createdAt?.formatted(.relative(presentation: .named)) ?? "")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Undo") { model.undoMerge(change) }
                            .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    static func describe(_ change: CodebookChange, in project: Project) -> String {
        let target = project.code(id: change.codeID)?.name ?? "?"
        let payload = change.undoPayload.flatMap { try? JSONDecoder().decode(MergeUndoPayload.self, from: $0) }
        let sources = payload?.sourceCodeIDs.compactMap { project.code(id: $0)?.name } ?? []
        return "\(sources.joined(separator: ", ")) → \(target)"
    }
}

struct NewCodeSheet: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var definition = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let duplicate = model.project.activeCodes.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).focused($nameFocused)
                    TextField("Definition (optional)", text: $definition, axis: .vertical).lineLimit(3...8)
                } footer: {
                    if duplicate { CautionLabel("A code with this name already exists.") }
                }
            }
            .navigationTitle("New Code")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!name.isEmpty || !definition.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CancelEditingButton(isDirty: !name.isEmpty || !definition.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add Code") {
                        model.perform { _ = try RedefinitionService($0).createCode(name: trimmed, definition: definition, in: model.project) }
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty || duplicate)
                }
            }
        }
        .onAppear { nameFocused = true }
    }
}

// MARK: - Code detail

struct CodeDetailLoader: View {
    @Environment(WorkspaceModel.self) private var model
    let id: NSManagedObjectID

    var body: some View {
        _ = model.app.changeToken
        return Group {
            if let code = try? model.app.controller.viewContext.existingObject(with: id) as? Code,
                !code.isDeleted, !code.isMerged
            {
                CodeDetailView(code: code)
            } else {
                ContentUnavailableView(
                    "Code Not Available", systemImage: "tag.slash",
                    description: Text("It was merged into another code or removed."))
            }
        }
    }
}

/// One code: definition (with "clarification only"), merge, highlight, and
/// every visible excerpt across transcripts.
struct CodeDetailView: View {
    @Environment(WorkspaceModel.self) private var model
    let code: Code
    @State private var name = ""
    @State private var definition = ""
    @State private var clarificationOnly = false
    @State private var mergeTarget: Code?

    var body: some View {
        let excerpts = model.visibleCodings(of: code)
        let queued = code.codings.filter(\.isQueued).count
        let transcripts = Set(excerpts.compactMap { $0.turn?.transcript })
        let dirty = name != code.name || definition != code.definition
        List {
            Section {
                // The name is the navigation title (and editable below), so
                // this row is only the code's color and its counts.
                HStack(spacing: 12) {
                    CodeSwatch(code: code, size: 12)
                    Text("\(excerpts.count) excerpts in \(transcripts.count) transcripts · revision \(code.definitionRevision)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if queued > 0 {
                    Button {
                        model.open(.review)
                    } label: {
                        CautionLabel("\(queued) codings (all coders) to review after a definition change", systemImage: "exclamationmark.circle.fill")
                    }
                    .tint(.primary)
                }
                Toggle(
                    "Highlight in Transcript",
                    isOn: Binding(
                        get: { model.highlightedCode == code },
                        set: { model.highlightedCode = $0 ? code : nil }))
                Button {
                    model.filterCodes = [code]
                    model.sidebarPath = [.panel(.filter)]
                } label: {
                    Label("Filter by This Code", systemImage: "line.3.horizontal.decrease.circle")
                }
            }

            Section {
                TextField("Name", text: $name)
                TextField("Definition", text: $definition, axis: .vertical).lineLimit(3...10)
                Toggle("Clarification only", isOn: $clarificationOnly)
            } header: {
                Text("Definition")
            } footer: {
                Text(clarificationOnly
                    ? "Saves the wording without queuing any coding for review (for example a typo fix)."
                    : "Narrowing or rewriting the definition puts every coding of this code in the review queue.")
            }

            Section {
                Menu {
                    ForEach(model.project.activeCodes.filter { $0 != code }, id: \.objectID) { target in
                        Button(target.name) { mergeTarget = target }
                    }
                } label: {
                    Label("Merge Into Another Code…", systemImage: "arrow.triangle.merge")
                }
            } header: {
                Text("Merge")
            } footer: {
                Text("Relabels every coding of “\(code.name)” at once, with no model call. You can undo it from Recent Merges.")
            }

            Section {
                if excerpts.isEmpty {
                    Text("No excerpts yet.").foregroundStyle(.secondary)
                }
                ForEach(excerpts, id: \.objectID) { coding in
                    Button {
                        model.reveal(coding)
                    } label: {
                        ExcerptRow(coding: coding)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the excerpt in the transcript")
                }
            } header: {
                Text("Excerpts (\(excerpts.count))")
            } footer: {
                if model.viewMode == .individual {
                    Text("Showing your codings. Switch to All to see every coder’s.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(code.name)
        .navigationBarTitleDisplayMode(.inline)
        // While the name or definition has unsaved edits, Back would lose
        // them: show Cancel and Save instead.
        .navigationBarBackButtonHidden(dirty)
        .toolbar {
            if dirty {
                ToolbarItem(placement: .cancellationAction) {
                    CancelEditingButton(isDirty: true, action: reset)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear(perform: reset)
        .onChange(of: code.definitionRevision) { reset() }
        .confirmationDialog(
            "Merge “\(code.name)” into “\(mergeTarget?.name ?? "")”?",
            isPresented: Binding(get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Merge") {
                guard let target = mergeTarget else { return }
                model.merge([code], into: target)
                mergeTarget = nil
                if code.isMerged { model.sidebarPath = [.panel(.codebook), .code(target.objectID)] }
            }
        } message: {
            Text("Every coding of “\(code.name)” will carry “\(mergeTarget?.name ?? "")”.")
        }
    }

    private func reset() {
        name = code.name
        definition = code.definition
        clarificationOnly = false
    }

    private func save() {
        let clarification = clarificationOnly
        if name != code.name { model.renameCode(code, to: name) }
        if definition != code.definition {
            model.perform { _ = try RedefinitionService($0).redefine(code, to: definition, clarificationOnly: clarification) }
        }
        reset()
    }
}

/// A coded excerpt: quote, transcript, coder.
struct ExcerptRow: View {
    @Environment(WorkspaceModel.self) private var model
    let coding: Coding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("“\(coding.quotedText)”").font(.callout).lineLimit(4).multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                Text(coding.turn?.transcript?.title ?? "")
                Text("·")
                Text(model.displayName(coding.coderID))
                if coding.isQueued {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        .accessibilityLabel("In the review queue")
                }
                if coding.needsReanchor {
                    CautionLabel("Needs placing again")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // Drag the quote into Notes or another app.
        .draggable(quote)
        .contextMenu {
            Button("Show in Transcript", systemImage: "text.viewfinder") { model.reveal(coding) }
            Button("Copy Quote", systemImage: "doc.on.doc") { UIPasteboard.general.string = quote }
            Divider()
            Button("Remove Coding…", systemImage: "minus.circle", role: .destructive) { model.removeCoding(coding) }
        }
    }

    /// The quote with where it came from, for dragging and copying.
    private var quote: String {
        "“\(coding.quotedText)” — \(coding.turn?.speakerLabel ?? ""), \(coding.turn?.transcript?.title ?? "")"
    }
}

// MARK: - Filter

/// Excerpts carrying any or all of a chosen set of codes, optionally by one
/// coder, grouped by transcript.
struct FilterPanel: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var showCodes = true
    @State private var didSetInitial = false

    struct Match: Identifiable {
        let turn: SpeakerTurn
        let range: NSRange
        let codes: [Code]
        let coders: [String]
        var id: String { "\(turn.objectID.uriRepresentation())#\(range.location):\(range.length)" }
        var text: String {
            let ns = turn.text as NSString
            return range.end <= ns.length ? ns.substring(with: range) : ""
        }
    }

    var body: some View {
        @Bindable var model = model
        _ = model.app.changeToken
        let coders = Array(Set(model.project.codes.flatMap(\.codings).filter { model.isVisible($0) }.map(\.coderID)))
            .sorted { model.displayName($0) < model.displayName($1) }
        let breakdown = overlapBreakdown()
        let picked = breakdown.first { $0.id == model.filterCombination }
        let results = picked.map { $0.regions.map { match(turn: $0.turn, range: $0.range, codings: $0.codings) } } ?? matches()
        let grouped = Dictionary(grouping: results) { $0.turn.transcript?.objectID }
        return List {
            Section {
                Picker("Match", selection: $model.filterMatch) {
                    ForEach(FilterMatch.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                Text(model.filterMatch == .any
                    ? "Excerpts with at least one selected code."
                    : "Text where all selected codes overlap.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 10, trailing: 0))
                Picker("Coded by", selection: $model.filterCoder) {
                    Text("Everyone").tag(String?.none)
                    ForEach(coders, id: \.self) { Text(model.displayName($0)).tag(Optional($0)) }
                }
            }

            Section {
                DisclosureGroup(isExpanded: $showCodes) {
                    ForEach(model.project.activeCodes, id: \.objectID) { code in
                        Button {
                            if model.filterCodes.contains(code) {
                                model.filterCodes.remove(code)
                            } else {
                                model.filterCodes.insert(code)
                            }
                        } label: {
                            HStack {
                                Image(systemName: model.filterCodes.contains(code) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(
                                        model.filterCodes.contains(code) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    .accessibilityHidden(true)
                                CodeSwatch(code: code)
                                Text(code.name).foregroundStyle(.primary)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(model.filterCodes.contains(code) ? .isSelected : [])
                    }
                } label: {
                    HStack {
                        Text("Codes")
                        Spacer()
                        Text(model.filterCodes.isEmpty ? "None selected" : "\(model.filterCodes.count) selected")
                            .foregroundStyle(.secondary)
                    }
                }
                if !model.filterCodes.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(model.filterCodes.sorted { $0.name < $1.name }, id: \.objectID) { code in
                            Button {
                                model.filterCodes.remove(code)
                            } label: {
                                HStack(spacing: 6) {
                                    CodeSwatch(code: code, size: 8)
                                    Text(code.name).font(.subheadline)
                                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                                .touchTarget()
                            }
                            .buttonStyle(.plain)
                            .hoverEffect(.highlight)
                            .accessibilityLabel("Remove \(code.name) from filter")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !breakdown.isEmpty {
                Section {
                    OverlapChart(combinations: breakdown)
                } header: {
                    Text("Overlap")
                } footer: {
                    Text(picked.map { "Showing only text carrying exactly \($0.label)." }
                        ?? "Excerpts by the exact codes they carry. Tap a bar, or choose from Show, to list only those excerpts.")
                }
            }

            if model.filterCodes.isEmpty {
                Section {
                    Text("Choose one or more codes to list every excerpt they cover. Choose All Codes to find text where codes co-occur.").foregroundStyle(.secondary)
                }
            } else if results.isEmpty {
                Section {
                    Text(model.filterMatch == .all
                        ? "No text carries all \(model.filterCodes.count) codes. Try Any Code."
                        : "No excerpts carry these codes.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(model.project.orderedTranscripts, id: \.objectID) { t in
                    if let items = grouped[t.objectID], !items.isEmpty {
                        Section("\(t.title) (\(items.count))") {
                            ForEach(items) { m in
                                let quote = "“\((m.turn.text as NSString).substring(with: m.range))” — \(m.turn.speakerLabel), \(t.title)"
                                Button {
                                    model.reveal(turn: m.turn, range: m.range)
                                } label: {
                                    matchRow(m)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows the excerpt in the transcript")
                                .draggable(quote)
                                .contextMenu {
                                    Button("Show in Transcript", systemImage: "text.viewfinder") {
                                        model.reveal(turn: m.turn, range: m.range)
                                    }
                                    Button("Copy Quote", systemImage: "doc.on.doc") { UIPasteboard.general.string = quote }
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Filter")
        .toolbar {
            if !model.filterCodes.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear Selection") { model.filterCodes = [] }
                }
            }
        }
        .onAppear {
            if !didSetInitial {
                showCodes = model.filterCodes.isEmpty
                didSetInitial = true
            }
        }
        // A coder can drop out of the list (their last coding removed, or the
        // view switched to your codings only); don't keep filtering by them.
        .onChange(of: coders, initial: true) { _, list in
            if let c = model.filterCoder, !list.contains(c) { model.filterCoder = nil }
        }
    }

    private func matchRow(_ m: Match) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("“\(m.text)”").font(.callout).lineLimit(4).multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                ForEach(m.codes, id: \.objectID) { c in
                    HStack(spacing: 3) {
                        CodeSwatch(code: c, size: 7)
                        Text(c.name)
                    }
                }
                Text("· " + m.coders.map { model.displayName($0) }.joined(separator: ", "))
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// How the selected codes overlap: stretches of text grouped by the exact
    /// combination of selected codes on them (shared with the Mac's chart).
    private func overlapBreakdown() -> [OverlapCombination] {
        guard model.filterCodes.count > 1 else { return [] }
        let query = ExcerptQuery(
            codes: model.filterCodes, match: model.filterMatch == .all ? .all : .any,
            coders: model.filterCoder.map { [$0] })
        return query.overlapBreakdown(in: model.project) { model.isVisible($0) }
    }

    /// The matching excerpts in transcript order. "Any" lists each excerpt
    /// (turn and range) carrying a selected code; "All" lists the text where
    /// codings of every selected code overlap in one turn.
    private func matches() -> [Match] {
        let selected = model.filterCodes
        guard !selected.isEmpty else { return [] }
        var out: [Match] = []
        for t in model.project.orderedTranscripts {
            for turn in t.orderedTurns {
                let codings = model.visibleCodings(in: turn).filter {
                    guard let code = $0.code, selected.contains(code) else { return false }
                    return model.filterCoder == nil || $0.coderID == model.filterCoder
                }
                guard !codings.isEmpty else { continue }
                var inTurn: [Match] = []
                switch model.filterMatch {
                case .any:
                    let byRange = Dictionary(grouping: codings) { "\($0.startOffset):\($0.endOffset)" }
                    for group in byRange.values {
                        inTurn.append(match(turn: turn, range: group[0].range, codings: group))
                    }
                case .all:
                    inTurn = allMatches(turn: turn, codings: codings, selected: selected)
                }
                out += inTurn.sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
            }
        }
        return out
    }

    private func allMatches(turn: SpeakerTurn, codings: [Coding], selected: Set<Code>) -> [Match] {
        let byCode = Dictionary(grouping: codings) { $0.code! }
        guard byCode.count == selected.count else { return [] }
        let ordered = selected.sorted { (byCode[$0]?.count ?? 0) < (byCode[$1]?.count ?? 0) }
        // Intersect ranges code by code; keep every non-empty overlap.
        var frontier: [(NSRange, [Coding])] = (byCode[ordered[0]] ?? []).map { ($0.range, [$0]) }
        for code in ordered.dropFirst() {
            var next: [(NSRange, [Coding])] = []
            for (r, used) in frontier {
                for c in byCode[code] ?? [] {
                    let i = NSIntersectionRange(r, c.range)
                    if i.length > 0 { next.append((i, used + [c])) }
                }
            }
            frontier = next
            if frontier.isEmpty { return [] }
        }
        var seen = Set<String>()
        return frontier.compactMap { r, used in
            let key = "\(r.location):\(r.length)"
            guard seen.insert(key).inserted else { return nil }
            return match(turn: turn, range: r, codings: used)
        }
    }

    private func match(turn: SpeakerTurn, range: NSRange, codings: [Coding]) -> Match {
        let codes = Array(Set(codings.compactMap(\.code))).sorted { $0.name < $1.name }
        let coders = Array(Set(codings.map(\.coderID))).sorted()
        return Match(turn: turn, range: range, codes: codes, coders: coders)
    }
}

/// A horizontal bar per combination of the selected codes, sized by how many
/// stretches of text carry exactly that combination (as on the Mac). One
/// series, so one color and no legend; names sit above their bars and counts
/// at the bar ends. Tapping a bar (each band is a 44 pt target) narrows the
/// excerpt list below to that combination; the Show menu is the same choice
/// for VoiceOver and keyboard users.
struct OverlapChart: View {
    @Environment(WorkspaceModel.self) private var model
    let combinations: [OverlapCombination]

    private static let maxBars = 12
    /// Each bar's band and the name above it grow with Dynamic Type.
    @ScaledMetric(relativeTo: .subheadline) private var band: CGFloat = 48
    @ScaledMetric(relativeTo: .subheadline) private var labelHeight: CGFloat = 20
    @ScaledMetric(relativeTo: .caption) private var countHeight: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shown = Array(combinations.prefix(Self.maxBars))
        let hidden = combinations.count - shown.count
        let picked = model.filterCombination
        VStack(alignment: .leading, spacing: 8) {
            Picker("Show", selection: Binding(get: { model.filterCombination }, set: { model.filterCombination = $0 })) {
                Text("All Excerpts").tag(String?.none)
                ForEach(combinations) { c in
                    Text("\(c.label) (\(c.count))").tag(Optional(c.id))
                }
            }
            .pickerStyle(.menu)
            if typeSize.isAccessibilitySize {
                // At accessibility sizes a chart's labels can't fit: a list.
                ForEach(shown) { combo in
                    Button {
                        model.filterCombination = picked == combo.id ? nil : combo.id
                    } label: {
                        LabeledContent(combo.label, value: "\(combo.count)")
                            .foregroundStyle(picked == nil || picked == combo.id ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked == combo.id ? .isSelected : [])
                }
            } else {
                chart(shown, picked: picked)
            }
            if hidden > 0 {
                Text("\(hidden) smaller combination\(hidden == 1 ? "" : "s") not shown")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func chart(_ shown: [OverlapCombination], picked: String?) -> some View {
        let maxCount = shown.map(\.count).max() ?? 1
        return Chart(shown) { combo in
                BarMark(
                    x: .value("Excerpts", combo.count),
                    y: .value("Codes", combo.label),
                    height: .fixed(16)
                )
                .cornerRadius(4)
                .foregroundStyle(model.project.accent.color.opacity(picked == nil || picked == combo.id ? 1 : 0.3))
                .accessibilityLabel(combo.label)
                .accessibilityValue("\(combo.count) excerpts")
            }
            // Headroom for the counts at the ends of the longest bars.
            .chartXScale(domain: 0...(Double(maxCount) * 1.15 + 0.5))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color(uiColor: .separator))
                    AxisValueLabel().foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        labels(proxy, geo, shown: shown, picked: picked)
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { point in
                                guard let c = combination(at: point, proxy, geo, in: shown) else { return }
                                model.filterCombination = picked == c.id ? nil : c.id
                            }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 10)
            .frame(height: CGFloat(shown.count) * band + 24)
    }

    /// Each combination's name above its bar (long names never squeeze the
    /// plot) and its count at the bar's end. Drawn over the plot rather than
    /// as mark annotations, which didn't render inside a list row here.
    private func labels(_ proxy: ChartProxy, _ geo: GeometryProxy, shown: [OverlapCombination], picked: String?) -> some View {
        let plot = proxy.plotFrame.map { geo[$0] } ?? .zero
        return ForEach(shown) { combo in
            if let y = proxy.position(forY: combo.label), let x = proxy.position(forX: combo.count) {
                Text(combo.label)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .frame(width: max(0, plot.width), height: labelHeight, alignment: .bottomLeading)
                    .offset(x: plot.minX, y: plot.minY + y - 8 - 3 - labelHeight)
                Text("\(combo.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(picked == combo.id ? Color.primary : Color.secondary)
                    .fixedSize()
                    .frame(height: countHeight, alignment: .leading)
                    .offset(x: plot.minX + x + 6, y: plot.minY + y - 8)
            }
        }
        .allowsHitTesting(false)
    }

    /// The bar under a point: the band of the y-axis category it falls in.
    private func combination(at point: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy, in shown: [OverlapCombination])
        -> OverlapCombination?
    {
        guard let plot = proxy.plotFrame else { return nil }
        let y = point.y - geo[plot].origin.y
        guard let label: String = proxy.value(atY: y) else { return nil }
        return shown.first { $0.label == label }
    }
}

/// A simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}
