import GladeCodebook
import GladeStore
import SwiftUI

/// The quick-code popover over a transcript selection (a sheet in compact
/// width): type to find a code, Return applies the highlighted match or
/// creates the code when nothing matches, or tap a row. Codes already on the
/// text are removable chips. It stays open so several codes can go on one
/// excerpt; Details opens the Selection inspector. Adapted from the Mac's
/// `QuickCodeView` for touch: 44 pt rows, no hover highlighting, and the
/// keyboard comes up only when the popover was asked for to type a code.
struct QuickCodeView: View {
    @Environment(WorkspaceModel.self) private var model
    let request: QuickCodeRequest
    /// Shown as a sheet (compact width) rather than a popover. Passed in by
    /// the presenter: a popover's own content always reports compact width.
    let isSheet: Bool
    let showDetails: () -> Void
    let close: () -> Void

    @State private var query = ""
    /// The row Return acts on. Nothing is highlighted until you type or press
    /// Down Arrow, so Return in an empty field closes the popover instead of
    /// coding the text.
    @State private var highlighted: Int?
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    private var selection: TurnSelection { request.selection }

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
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("“\(selection.text)”")
                        .font(.footnote).foregroundStyle(.secondary)
                    if isSheet {
                        // A sheet can't be tapped away like a popover, and
                        // in landscape it covers the whole phone.
                        Spacer(minLength: 8)
                        Button(role: .close, action: close)
                    }
                }
                    .lineLimit(2).truncationMode(.middle)
                if !applied.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(applied, id: \.objectID) { chip($0) }
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "tag").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Add a Code", text: $query, prompt: Text(applied.isEmpty ? "Type a code…" : "Add another code…"))
                        .focused($fieldFocused)
                        .textInputAutocapitalization(.sentences)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { submit(options, current) }
                        .onKeyPress(.downArrow) {
                            move(to: current.map { min($0 + 1, options.count - 1) } ?? 0, in: options)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            move(to: max((current ?? 0) - 1, 0), in: options)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                        .accessibilityHint("Return applies the highlighted code, or creates a new code when none match.")
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Label("Clear", systemImage: "xmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(minHeight: 36)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            if !options.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                                row(option, isHighlighted: i == current)
                                    .id(option.id)
                            }
                        }
                        .padding(6)
                    }
                    // A popover sizes to its content; a sheet fills its detent.
                    .frame(height: isSheet ? nil : min(CGFloat(options.count) * (rowHeight + 2) + 12, (rowHeight + 2) * 6 + 12))
                    .onChange(of: current) { _, i in
                        if let i, options.indices.contains(i) { proxy.scrollTo(options[i].id) }
                    }
                }
            }

            Divider()
            HStack {
                Text(hint(options, current))
                    .font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button(action: showDetails) {
                    Label("Details", systemImage: "sidebar.trailing")
                }
                .frame(minHeight: 44)
                .hoverEffect()
                .accessibilityHint("Shows codes, notes, and suggestions for this text in the inspector")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .frame(idealWidth: 360, maxWidth: isSheet ? .infinity : 400)
        .onChange(of: query) { highlighted = query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : 0 }
        .task {
            guard request.focusField else { return }
            // Give the popover a moment to finish presenting.
            try? await Task.sleep(for: .milliseconds(150))
            fieldFocused = true
        }
    }

    // MARK: Pieces

    private func chip(_ coding: Coding) -> some View {
        let name = coding.code?.name ?? "?"
        // A tap opens a menu rather than removing at once: the chip sits right
        // next to the search field, and removing is a deliberate act.
        return Menu {
            Button("Remove “\(name)”", systemImage: "minus.circle", role: .destructive) {
                model.removeCoding(coding)
            }
        } label: {
            HStack(spacing: 6) {
                CodeSwatch(code: coding.code, size: 8)
                Text(name).font(.subheadline).lineLimit(1).foregroundStyle(.primary)
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(CodeColor.color(for: coding.code).opacity(0.16), in: Capsule())
            .touchTarget()
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(name)
        .accessibilityHint("Shows the option to remove this code from the selected text")
    }

    private func row(_ option: Option, isHighlighted: Bool) -> some View {
        Button {
            activate(option)
        } label: {
            HStack(spacing: 10) {
                switch option {
                case .code(let code):
                    CodeSwatch(code: code, size: 10)
                    Text(code.name).lineLimit(1)
                    Spacer()
                    let n = code.codings.filter { !$0.isDeleted && model.isVisible($0) }.count
                    Text("\(n)").monospacedDigit()
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Color.secondary)
                        .accessibilityLabel("\(n) codings")
                case .create(let name):
                    Image(systemName: "plus.circle.fill").accessibilityHidden(true)
                    Text("Create “\(name)”").lineLimit(1)
                    Spacer()
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: rowHeight)
            .foregroundStyle(isHighlighted ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 10).fill(isHighlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityHint(accessibilityHint(option))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    // MARK: Logic

    /// Your codings already covering this text (this excerpt or a longer one).
    private var appliedCodings: [Coding] {
        guard selection.isValid else { return [] }
        return selection.turn.codings(by: model.coderID, covering: selection.range)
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
    /// With no query, the most used codes come first. (Same as the Mac.)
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
        guard sel.isValid else { return }
        switch option {
        case .code(let code):
            model.applyCode(code, to: sel)
        case .create(let name):
            model.createCode(named: name, andApplyTo: sel)
        }
        let wasTyping = fieldFocused || !query.isEmpty
        query = ""
        highlighted = nil
        // Return ends editing on iOS; keep typing codes if that's how this one went on.
        if wasTyping {
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                fieldFocused = true
            }
        }
    }

    private func hint(_ options: [Option], _ current: Int?) -> String {
        guard let current, options.indices.contains(current) else {
            return query.isEmpty ? "Type to find a code, or tap one" : "No codes"
        }
        switch options[current] {
        case .code(let c): return "Return applies “\(c.name)”"
        case .create(let n): return "Return creates “\(n)”"
        }
    }

    private func accessibilityHint(_ option: Option) -> String {
        switch option {
        case .code(let c): c.definition.isEmpty ? "Applies \(c.name)" : c.definition
        case .create(let n): "Adds “\(n)” to the codebook and applies it"
        }
    }
}
