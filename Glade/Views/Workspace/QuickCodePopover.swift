import GladeCodebook
import GladeStore
import SwiftUI

/// The popover that opens over a selection: type to find a code, Return to
/// apply the highlighted match, or create the code when nothing matches.
/// Stays open so several codes can go on one excerpt; Escape closes it.
struct QuickCodeView: View {
    @Environment(WorkspaceModel.self) private var model
    let selection: TurnSelection
    let showDetails: () -> Void
    let close: () -> Void

    @State private var query = ""
    /// The row Return acts on. Nothing is highlighted until you type or press
    /// Down Arrow, so Return in an empty field closes the popover instead of
    /// coding the text.
    @State private var highlighted: Int?
    @FocusState private var fieldFocused: Bool

    enum Option: Identifiable {
        case code(Code)
        case create(String)
        var id: String {
            switch self {
            case .code(let c): c.objectID.uriRepresentation().absoluteString
            case .create(let name): "create:" + name
            }
        }
    }

    var body: some View {
        _ = model.app.changeToken
        let applied = appliedCodings
        let options = options(excluding: Set(applied.compactMap(\.code)))
        let current = highlighted.map { min($0, options.count - 1) }.flatMap { $0 >= 0 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("“\(selection.text)”")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
                if !applied.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(applied, id: \.objectID) { chip($0) }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "tag").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Add a Code", text: $query, prompt: Text(applied.isEmpty ? "Type a code…" : "Add another code…"))
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($fieldFocused)
                        .onSubmit { submit(options, current) }
                        .onKeyPress(.downArrow) {
                            move(to: current.map { min($0 + 1, options.count - 1) } ?? 0, in: options)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            move(to: max((current ?? 0) - 1, 0), in: options)
                            return .handled
                        }
                        .onExitCommand(perform: close)
                        .accessibilityHint("Return applies the highlighted code, or creates a new code when none match.")
                }
            }
            .padding(12)

            if !options.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                                row(option, isHighlighted: i == current)
                                    .id(option.id)
                                    .onHover { if $0 { highlighted = i } }
                            }
                        }
                        .padding(5)
                    }
                    .frame(height: min(CGFloat(options.count) * 27 + 10, 27 * 7 + 10))
                    .onChange(of: current) { _, i in
                        if let i, options.indices.contains(i) { proxy.scrollTo(options[i].id) }
                    }
                }
            }

            Divider()
            HStack {
                Text(hint(options, current))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button(action: showDetails) {
                    Label("Details", systemImage: "sidebar.trailing")
                }
                .buttonStyle(.borderless)
                .help("Show codes, notes, and suggestions for this text in the inspector")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: 320)
        .background {
            // ⌘C copies the selected text while the field is empty, as it
            // would in the transcript.
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(selection.text, forType: .string)
            }
            .keyboardShortcut("c")
            .disabled(!query.isEmpty)
            .hidden()
        }
        .onChange(of: query) { highlighted = query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : 0 }
        .task {
            // Give the popover's window a moment to become key.
            try? await Task.sleep(for: .milliseconds(50))
            fieldFocused = true
        }
    }

    // MARK: Pieces

    private func chip(_ coding: Coding) -> some View {
        HStack(spacing: 4) {
            CodeSwatch(code: coding.code, size: 7)
            Text(coding.code?.name ?? "?").font(.callout).lineLimit(1)
            Button {
                model.removeCoding(coding)
            } label: {
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Remove \(coding.code?.name ?? "this code") from this text")
            .accessibilityLabel("Remove \(coding.code?.name ?? "code")")
        }
        .padding(.leading, 7)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(CodeColor.color(for: coding.code).opacity(0.16), in: Capsule())
        .accessibilityElement(children: .contain)
    }

    private func row(_ option: Option, isHighlighted: Bool) -> some View {
        Button {
            activate(option)
        } label: {
            HStack(spacing: 8) {
                switch option {
                case .code(let code):
                    CodeSwatch(code: code, size: 9)
                    Text(code.name).lineLimit(1)
                    Spacer()
                    let n = code.codings.filter { !$0.isDeleted && model.isVisible($0) }.count
                    Text("\(n)").monospacedDigit()
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.8) : Color.secondary)
                        .accessibilityLabel("\(n) codings")
                case .create(let name):
                    Image(systemName: "plus.circle.fill").accessibilityHidden(true)
                    Text("Create “\(name)”").lineLimit(1)
                    Spacer()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .foregroundStyle(isHighlighted ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 5).fill(isHighlighted ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText(option))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    // MARK: Logic

    /// Your codings already covering this text (this excerpt or a longer one).
    private var appliedCodings: [Coding] {
        selection.turn.codings(by: model.coderID, covering: selection.range)
    }

    private func options(excluding applied: Set<Code>) -> [Option] {
        let name = query.trimmingCharacters(in: .whitespaces)
        let ranked = Self.rank(model.project.activeCodes.filter { !applied.contains($0) }, query: name, isVisible: model.isVisible)
        var out = ranked.prefix(40).map(Option.code)
        let exists = model.project.activeCodes.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        if !name.isEmpty, !exists { out.append(.create(name)) }
        return out
    }

    /// Codes ordered for a query: exact name, then name prefix, word prefix,
    /// anywhere in the name, letters in order, and finally the definition.
    /// With no query, the most used codes come first.
    static func rank(_ codes: [Code], query: String, isVisible: (Coding) -> Bool) -> [Code] {
        guard !query.isEmpty else {
            return codes.map { c in (c, c.codings.filter { !$0.isDeleted && isVisible($0) }.count) }
                .sorted { ($0.1, $1.0.name) > ($1.1, $0.0.name) }
                .map(\.0)
        }
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        func score(_ code: Code) -> Int? {
            let name = code.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if name == q { return 0 }
            if name.hasPrefix(q) { return 1 }
            let words = name.split { !$0.isLetter && !$0.isNumber }
            if words.contains(where: { $0.hasPrefix(q) }) { return 2 }
            if name.contains(q) { return 3 }
            var rest = Substring(name)
            if q.allSatisfy({ ch in
                guard let i = rest.firstIndex(of: ch) else { return false }
                rest = rest[rest.index(after: i)...]
                return true
            }) { return 4 }
            if code.definition.localizedCaseInsensitiveContains(query) { return 5 }
            return nil
        }
        return codes.compactMap { c in score(c).map { (c, $0) } }
            .sorted { ($0.1, $0.0.name.localizedLowercase) < ($1.1, $1.0.name.localizedLowercase) }
            .map(\.0)
    }

    private func submit(_ options: [Option], _ current: Int?) {
        guard let current, options.indices.contains(current) else {
            if query.trimmingCharacters(in: .whitespaces).isEmpty { close() }
            return
        }
        activate(options[current])
    }

    private func move(to i: Int, in options: [Option]) {
        guard options.indices.contains(i) else { return }
        highlighted = i
        let name: String
        switch options[i] {
        case .code(let c): name = c.name
        case .create(let n): name = "Create \(n)"
        }
        AccessibilityNotification.Announcement(name).post()
    }

    private func activate(_ option: Option) {
        let sel = selection
        switch option {
        case .code(let code):
            model.applyCode(code, to: sel)
        case .create(let name):
            model.createCode(named: name, andApplyTo: sel)
        }
        query = ""
        highlighted = nil
        fieldFocused = true
    }

    private func hint(_ options: [Option], _ current: Int?) -> String {
        guard let current, options.indices.contains(current) else {
            return query.isEmpty ? "Type to find a code · Esc to close" : "No codes"
        }
        switch options[current] {
        case .code(let c): return "Return applies “\(c.name)”"
        case .create(let n): return "Return creates “\(n)”"
        }
    }

    private func helpText(_ option: Option) -> String {
        switch option {
        case .code(let c): c.definition.isEmpty ? "Apply \(c.name)" : c.definition
        case .create(let n): "Add “\(n)” to the codebook and apply it"
        }
    }
}
