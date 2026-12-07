import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

// MARK: - Review queue (G11)

struct ReviewPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        let groups = model.ctx.map { ReviewQueue($0).groups(in: model.project) } ?? []
        return Group {
            if groups.isEmpty {
                ContentUnavailableView(
                    "Nothing to Review", systemImage: "checkmark.circle",
                    description: Text("When you narrow or rewrite a code’s definition, every coding it affects appears here for review."))
            } else {
                // One section per code: what changed, then each coding to review.
                List {
                    ForEach(groups) { group in ReviewGroupView(group: group) }
                }
                .listStyle(.insetGrouped)
            }
        }
    }
}

struct ReviewGroupView: View {
    @Environment(WorkspaceModel.self) private var model
    let group: ReviewQueue.Group

    var body: some View {
        let running = model.runningGroups[group.id] != nil
        let progress = model.runProgress[group.id]
        let suggested = group.items.filter { ReviewQueue.currentSuggestion(for: $0) != nil }.count
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    CodeSwatch(code: group.code, size: 12)
                    Text(group.code.name).font(.headline).layoutPriority(1)
                    Spacer(minLength: 4)
                    Text("\(group.items.count)")
                        .font(.caption.bold()).foregroundStyle(.primary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.orange.opacity(0.25), in: Capsule())
                        .accessibilityLabel("\(group.items.count) to review")
                }
                if let change = group.latestChange {
                    Text("Changed by \(model.displayName(change.authorCoderID)) \(change.createdAt?.formatted(.relative(presentation: .named)) ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DefinitionDiff(old: group.latestChange?.oldDefinition, new: group.code.definition)

                if running {
                    HStack {
                        ProgressView(value: Double(progress?.0 ?? 0), total: Double(max(progress?.1 ?? 1, 1)))
                            .accessibilityLabel("Assistant progress")
                        Text("\(progress?.0 ?? 0)/\(progress?.1 ?? group.items.count)").font(.caption).monospacedDigit()
                        Button("Cancel", role: .cancel) { model.cancelAssistant(for: group) }
                            .buttonStyle(.bordered)
                    }
                }
                // Stacked: the inspector column is too narrow for both side by side.
                VStack(alignment: .leading, spacing: 8) { groupButtons(running: running, suggested: suggested) }
            }
            .padding(.vertical, 4)
            .onAppear { model.shownGroups.insert(group.id) }

            ForEach(group.items, id: \.objectID) { coding in
                ReviewItemView(coding: coding, group: group)
            }
        }
    }

    @ViewBuilder private func groupButtons(running: Bool, suggested: Int) -> some View {
        if !running, model.assistantAvailable {
            Button {
                model.askAssistant(for: group)
            } label: {
                Label("Ask Assistant", systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .disabled(suggested == group.items.count)
        }
        Button {
            model.perform { _ = try ReviewQueue($0).applySuggestions(in: group) }
        } label: {
            Label("Apply Suggestions", systemImage: "checkmark.rectangle.stack")
        }
        .buttonStyle(.bordered)
        .disabled(suggested == 0 || running || !model.shownGroups.contains(group.id))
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
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.reveal(coding)
            } label: {
                ExcerptRow(coding: coding)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityHint("Shows the excerpt in the transcript")
            if coding.seenRevision + 1 < group.code.definitionRevision,
                let old = RedefinitionService.definition(of: group.code, atRevision: coding.seenRevision)
            {
                Text("Last reviewed against: \(old)").font(.caption).foregroundStyle(.secondary)
            }
            if let s = suggestion { SuggestionBadge(proposal: s, project: model.project) }
            // Side by side when they fit; stacked at large Dynamic Type sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { decisionButtons(suggestion) }
                VStack(alignment: .leading, spacing: 8) { decisionButtons(suggestion) }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder private func decisionButtons(_ suggestion: Proposal?) -> some View {
        Button("Keep") { model.perform { try ReviewQueue($0).decide(coding, .keep) } }
        Menu("Change To") {
            if let id = suggestion?.suggestedCodeID, let target = model.project.code(id: id) {
                Button("\(target.name) (suggested)") {
                    model.changeCode(coding, to: target)
                }
                Divider()
            }
            ForEach(model.project.activeCodes.filter { $0 != group.code }, id: \.objectID) { target in
                Button(target.name) { model.changeCode(coding, to: target) }
            }
        }
        Button("Remove", role: .destructive) { model.removeCoding(coding) }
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
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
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

// MARK: - Notes (G14)

struct NotesPanel: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var codeFilter: Code?
    @State private var authorFilter: String?

    var body: some View {
        _ = model.app.changeToken
        let all = model.project.orderedTranscripts.flatMap(\.orderedTurns).flatMap { model.visibleNotes(in: $0) }
        let authors = Array(Set(all.map(\.authorCoderID))).sorted()
        let notes = all.filter { n in
            (codeFilter.map { NoteService.codes(on: n).contains($0) } ?? true)
                && (authorFilter == nil || n.authorCoderID == authorFilter)
        }
        return List {
            Section {
                Picker("Code", selection: $codeFilter) {
                    Text("Any Code").tag(Code?.none)
                    ForEach(model.project.activeCodes, id: \.objectID) { Text($0.name).tag(Optional($0)) }
                }
                Picker("Author", selection: $authorFilter) {
                    Text("Anyone").tag(String?.none)
                    ForEach(authors, id: \.self) { Text(model.displayName($0)).tag(Optional($0)) }
                }
            } footer: {
                Text("Notes are never sent to a model.")
            }
            if notes.isEmpty, !all.isEmpty {
                // The filters hide every note: say so, and offer the way back.
                ContentUnavailableView {
                    Label("No Matching Notes", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No note matches this code and author.")
                } actions: {
                    Button("Clear Filters") {
                        codeFilter = nil
                        authorFilter = nil
                    }
                }
            }
            ForEach(notes, id: \.objectID) { note in
                Section {
                    Button {
                        model.reveal(note)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("“\(note.quotedText)”").font(.callout).foregroundStyle(.secondary).lineLimit(3)
                                .multilineTextAlignment(.leading)
                            Text(note.turn?.transcript?.title ?? "").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the note’s text in the transcript")
                    NoteRow(note: note)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            // No notes at all: the filters have nothing to filter.
            if all.isEmpty {
                ContentUnavailableView(
                    "No Notes", systemImage: "note.text",
                    description: Text("Select text in a transcript, then choose Add Note."))
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
    }
}

// MARK: - Disagreements (G9)

struct DisagreementsPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        return Group {
            if model.viewMode != .all {
                ContentUnavailableView {
                    Label("Switch to All View", systemImage: "person.2")
                } description: {
                    Text("Disagreements compare your codings with other coders’ codings.")
                } actions: {
                    Button("Show All Coders") { model.viewMode = .all }.buttonStyle(.borderedProminent)
                }
            } else {
                let items = DisagreementFinder.find(in: model.project)
                if items.isEmpty {
                    ContentUnavailableView(
                        "No Disagreements", systemImage: "checkmark.seal",
                        description: Text("Places where two coders applied different codes to overlapping text appear here."))
                } else {
                    // One section per disagreement.
                    List {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            Section {
                                DisagreementRow(item: item)
                            } header: {
                                if i == 0 {
                                    Text("\(items.count) places where coders applied different codes to overlapping text.")
                                        .textCase(nil)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
    }
}

struct DisagreementRow: View {
    @Environment(WorkspaceModel.self) private var model
    let item: Disagreement
    @State private var agreed: Set<Code> = []
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.reveal(turn: item.turn, range: item.overlap)
            } label: {
                Text("“\(item.overlapText)”").font(.callout).lineLimit(typeSize.isAccessibilitySize ? 8 : 3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityHint("Shows this text in the transcript")
            Text(item.turn.transcript?.title ?? "").font(.caption).foregroundStyle(.secondary)
            side(item.a)
            side(item.b)
            DisclosureGroup("Choose Agreed Codes", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Agreed codes for this text:").font(.caption)
                    ForEach(item.allCodes.sorted { $0.name < $1.name }, id: \.objectID) { code in
                        Toggle(isOn: Binding(
                            get: { agreed.contains(code) },
                            set: { if $0 { agreed.insert(code) } else { agreed.remove(code) } }))
                        {
                            HStack(spacing: 6) {
                                CodeSwatch(code: code, size: 8)
                                Text(code.name)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Resolve") {
                            model.requestResolve(item, agreed: agreed)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(agreed.isEmpty)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
        .onAppear { agreed = item.a.codes.intersection(item.b.codes) }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private func side(_ s: Disagreement.Side) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .top))
        return layout {
            Text(model.displayName(s.coderID)).font(.caption.bold())
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(s.codes.sorted { $0.name < $1.name }, id: \.objectID) { c in
                    HStack(spacing: 4) {
                        CodeSwatch(code: c, size: 7)
                        Text(c.name).font(.caption)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Notices

struct NoticesPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        return Group {
            if let ctx = model.ctx {
                content(NoticeFeed(ctx))
            } else {
                ProgressView()
            }
        }
    }

    @ViewBuilder private func content(_ feed: NoticeFeed) -> some View {
        let n = feed.notices(for: model.project)
        if n.count == 0 {
            ContentUnavailableView(
                "No Notices", systemImage: "bell.slash",
                description: Text("Changes other coders make to your work appear here."))
        } else {
            List {
                if n.needsAttentionCodings.count + n.needsAttentionNotes.count > 0 {
                    Section("Needs Attention") {
                        ForEach(n.needsAttentionCodings, id: \.objectID) { c in
                            PlaceAgainRow(title: c.code?.name ?? "Coding", quoted: c.quotedText) { model.reveal(c) } place: { sel in
                                model.perform { try Reanchorer($0).placeAgain(c, range: sel.range, in: sel.turn) }
                            }
                        }
                        ForEach(n.needsAttentionNotes, id: \.objectID) { note in
                            PlaceAgainRow(title: "Note", quoted: note.quotedText) { model.reveal(note) } place: { sel in
                                model.perform { try Reanchorer($0).placeAgain(note, range: sel.range, in: sel.turn) }
                            }
                        }
                    }
                }
                if !n.queuedByOthers.isEmpty {
                    Section("In Review After a Definition Change") {
                        ForEach(n.queuedByOthers, id: \.objectID) { c in
                            Button("\(c.code?.name ?? ""): “\(c.quotedText)”") { model.open(.review) }
                                .lineLimit(2)
                        }
                    }
                }
                if !n.removals.isEmpty {
                    Section("Your Codings Removed by Others") {
                        ForEach(n.removals, id: \.objectID) { r in
                            Text("\(model.project.code(id: r.codeID)?.name ?? "A code") removed by \(model.displayName(r.removedByCoderID)) \(r.removedAt?.formatted(.relative(presentation: .named)) ?? "")")
                                .font(.callout)
                        }
                    }
                }
                if !n.editedByOthers.isEmpty {
                    Section("Your Codings Edited by Others") {
                        ForEach(n.editedByOthers, id: \.objectID) { c in
                            Button("\(c.code?.name ?? ""), edited by \(model.displayName(c.lastEditedByCoderID))") {
                                model.reveal(c)
                            }
                        }
                        Button("Mark as Seen") { feed.markOpened(model.project) }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }
}

struct PlaceAgainRow: View {
    @Environment(WorkspaceModel.self) private var model
    let title: String
    let quoted: String
    let show: () -> Void
    let place: (TurnSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.bold())
            Text("Was on: “\(quoted)”").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Button("Show", action: show)
                Button("Place on Current Selection") { if let s = model.selection { place(s) } }
                    .disabled(model.selection == nil || model.selection?.range.length == 0)
            }
            .buttonStyle(.bordered)
        }
    }
}
