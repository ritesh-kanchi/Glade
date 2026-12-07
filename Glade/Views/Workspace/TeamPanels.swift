import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI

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
            (codeFilter == nil || NoteService.codes(on: n).contains(codeFilter!))
                && (authorFilter == nil || n.authorCoderID == authorFilter)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Code", selection: $codeFilter) {
                    Text("Any Code").tag(Code?.none)
                    ForEach(model.project.activeCodes, id: \.objectID) { Text($0.name).tag(Optional($0)) }
                }
                Picker("Author", selection: $authorFilter) {
                    Text("Anyone").tag(String?.none)
                    ForEach(authors, id: \.self) { Text(model.app.identity.displayName(for: $0)).tag(Optional($0)) }
                }
            }
            .labelsHidden()
            if notes.isEmpty {
                ContentUnavailableView("No Notes", systemImage: "note.text", description: Text("Select text in a transcript and add a note in the Selection panel (⌥⌘K)."))
            }
            ForEach(notes, id: \.objectID) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        model.reveal(note)
                    } label: {
                        Text("“\(note.quotedText)”").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    Text(note.turn?.transcript?.title ?? "").font(.caption2).foregroundStyle(.tertiary)
                    NoteRow(note: note)
                }
            }
        }
    }
}

// MARK: - Disagreements (G9)

struct DisagreementsPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        if model.viewMode != .all {
            return AnyView(
                ContentUnavailableView {
                    Label("All Coders View Is Off", systemImage: "person.2")
                } description: {
                    Text("Disagreements compare your codings with other coders’ codings.")
                } actions: {
                    Button("Show All Coders") { model.viewMode = .all }
                })
        }
        let items = DisagreementFinder.find(in: model.project)
        if items.isEmpty {
            return AnyView(
                ContentUnavailableView(
                    "No Disagreements", systemImage: "checkmark.seal",
                    description: Text("Places where two coders applied different codes to overlapping text appear here.")))
        }
        return AnyView(
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("\(items.count) places where coders applied different codes to overlapping text.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(items) { DisagreementRow(item: $0) }
            })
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
                model.transcript = item.turn.transcript
                model.selection = TurnSelection(turn: item.turn, range: item.overlap)
                model.focusToken &+= 1
            } label: {
                Text("“\(item.overlapText)”").font(.callout).lineLimit(3).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            Text(item.turn.transcript?.title ?? "").font(.caption2).foregroundStyle(.secondary)
            side(item.a)
            side(item.b)
            DisclosureGroup("Choose Agreed Codes", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agreed codes for this text:").font(.caption)
                    ForEach(item.allCodes.sorted { $0.name < $1.name }, id: \.objectID) { code in
                        Toggle(isOn: Binding(
                            get: { agreed.contains(code) },
                            set: { if $0 { agreed.insert(code) } else { agreed.remove(code) } })
                        ) {
                            HStack(spacing: 4) {
                                CodeSwatch(code: code, size: 7)
                                Text(code.name)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                    HStack {
                        Spacer()
                        Button("Resolve") {
                            model.requestResolve(item, agreed: agreed)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(agreed.isEmpty)
                        .help("Set every involved coder’s codes on this text to the agreed codes")
                    }
                }
                .padding(.top, 4)
            }
            .font(.callout)
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .onAppear { agreed = item.a.codes.intersection(item.b.codes) }
    }

    private func side(_ s: Disagreement.Side) -> some View {
        HStack(alignment: .top) {
            Text(model.app.identity.displayName(for: s.coderID)).font(.caption.bold()).frame(width: 110, alignment: .leading)
            FlowCodes(codes: s.codes.sorted { $0.name < $1.name })
        }
    }
}

struct FlowCodes: View {
    let codes: [Code]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(codes, id: \.objectID) { c in
                HStack(spacing: 4) {
                    CodeSwatch(code: c, size: 7)
                    Text(c.name).font(.caption)
                }
            }
        }
    }
}

// MARK: - Notices

struct NoticesPanel: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        guard let ctx = model.ctx else { return AnyView(ProgressView()) }
        let feed = NoticeFeed(ctx)
        let n = feed.notices(for: model.project)
        return AnyView(
            VStack(alignment: .leading, spacing: 14) {
                if n.count == 0 {
                    ContentUnavailableView(
                        "No Notices", systemImage: "bell.slash",
                        description: Text("Changes other coders make to your work appear here."))
                }
                section("Needs Attention", n.needsAttentionCodings.count + n.needsAttentionNotes.count) {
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
                section("In Review After a Definition Change", n.queuedByOthers.count) {
                    ForEach(n.queuedByOthers, id: \.objectID) { c in
                        noticeRow("\(c.code?.name ?? ""): “\(c.quotedText)”") { model.inspectorTab = .review }
                    }
                }
                section("Your Codings Removed by Others", n.removals.count) {
                    ForEach(n.removals, id: \.objectID) { r in
                        Text("\(model.project.code(id: r.codeID)?.name ?? "A code") removed by \(model.app.identity.displayName(for: r.removedByCoderID)) \(r.removedAt?.formatted(.relative(presentation: .named)) ?? "")")
                            .font(.caption)
                    }
                }
                section("Your Codings Edited by Others", n.editedByOthers.count) {
                    ForEach(n.editedByOthers, id: \.objectID) { c in
                        noticeRow("\(c.code?.name ?? ""), edited by \(model.app.identity.displayName(for: c.lastEditedByCoderID))") { model.reveal(c) }
                    }
                    if !n.editedByOthers.isEmpty {
                        Button("Mark as Seen") { feed.markOpened(model.project) }.controlSize(.small)
                    }
                }
            })
    }

    @ViewBuilder
    private func section(_ title: String, _ count: Int, @ViewBuilder content: () -> some View) -> some View {
        if count > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(title) (\(count))").font(.subheadline.bold())
                    .accessibilityAddTraits(.isHeader)
                content()
            }
        }
    }

    private func noticeRow(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
    }
}

struct PlaceAgainRow: View {
    @Environment(WorkspaceModel.self) private var model
    let title: String
    let quoted: String
    let show: () -> Void
    let place: (TurnSelection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            Text("Was on: “\(quoted)”").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Button("Show", action: show)
                Button("Place on Current Selection") { if let s = model.selection { place(s) } }
                    .disabled(model.selection == nil || model.selection?.range.length == 0)
            }
            .controlSize(.small)
        }
    }
}
