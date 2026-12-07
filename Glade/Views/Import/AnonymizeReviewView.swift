import GladeAnonymize
import GladeStore
import SwiftUI

/// The upload privacy review (G3): flagged spans with categories, "not
/// checked" turns to acknowledge, the full anonymized text, add/remove/edit
/// flags, and Confirm, which is blocked while original identifiers remain.
struct AnonymizeReviewView: View {
    @Bindable var session: AnonymizationSession

    @State private var showAnonymized = false
    @State private var manualText = ""
    @State private var manualCategory: PlaceholderCategory = .person
    @State private var onlyAttention = false

    var body: some View {
        let result = session.result
        let leaks = PublishCheck.findLeaks(in: result, title: session.title)
        HSplitView {
            turnList(result)
                .frame(minWidth: 560)
            sidebar(result: result, leaks: leaks)
                .frame(minWidth: 300, idealWidth: 330, maxWidth: 400)
        }
    }

    // MARK: Turns

    private func turnList(_ result: AnonymizationResult) -> some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $showAnonymized) {
                    Text("Original with Flags").tag(false)
                    Text("Anonymized Preview").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)
                Toggle("Only turns needing attention", isOn: $onlyAttention).toggleStyle(.checkbox)
                Spacer()
            }
            .padding(10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(session.raw.enumerated()), id: \.offset) { i, turn in
                        if !onlyAttention || session.notChecked.contains(i) || !session.flags(inTurn: i).isEmpty {
                            turnRow(i, turn, result.turns[i])
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func turnRow(_ i: Int, _ turn: RawTurn, _ anon: AnonymizedTurn) -> some View {
        let notChecked = session.notChecked.contains(i)
        let acknowledged = session.acknowledged.contains(i)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(showAnonymized ? anon.speakerLabel : turn.speakerLabel)
                    .font(.caption.bold()).foregroundStyle(.secondary)
                if notChecked {
                    CautionLabel(
                        acknowledged ? "Not checked — acknowledged" : "Not checked by the model",
                        systemImage: acknowledged ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        tint: acknowledged ? .green : .orange
                    )
                    .font(.caption)
                    if !acknowledged {
                        Button("I’ve Read This Turn") { session.acknowledge(turn: i) }.controlSize(.small)
                    }
                }
            }
            if showAnonymized {
                Text(anon.text).textSelection(.enabled)
            } else {
                Text(highlighted(turn.text, flags: session.flags(inTurn: i))).textSelection(.enabled)
                let flags = session.flags(inTurn: i)
                if !flags.isEmpty {
                    FlagChips(session: session, flags: flags, text: turn.text)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8).fill(notChecked && !acknowledged ? Color.orange.opacity(0.08) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private func highlighted(_ text: String, flags: [Flag]) -> AttributedString {
        let ns = NSMutableAttributedString(string: text)
        for f in flags where f.range.end <= ns.length {
            ns.addAttribute(.backgroundColor, value: color(f.category).withAlphaComponent(0.3), range: f.range)
        }
        return (try? AttributedString(ns, including: \.appKit)) ?? AttributedString(text)
    }

    // MARK: Sidebar

    private func sidebar(result: AnonymizationResult, leaks: [PublishCheck.Leak]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Title") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Title", text: $session.title).textFieldStyle(.roundedBorder)
                        Text("Shared with collaborators. Don’t include names.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                GroupBox("Speakers") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.speakerLabels, id: \.self) { label in
                            HStack {
                                Text(label).lineLimit(1)
                                Spacer()
                                Picker("Role for \(label)", selection: Binding(
                                    get: { session.roles[label] ?? .interviewee },
                                    set: { session.roles[label] = $0 })) {
                                    Text("Interviewer").tag(SpeakerRole.interviewer)
                                    Text("Interviewee").tag(SpeakerRole.interviewee)
                                    Text("Other").tag(SpeakerRole.other)
                                }
                                .labelsHidden().frame(width: 130)
                            }
                        }
                        Text("Names are replaced with generated labels such as “Participant 1”.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                GroupBox("Flag Something the Detectors Missed") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Exact text, e.g. a name or place", text: $manualText).textFieldStyle(.roundedBorder)
                            .onSubmit(addManual)
                        HStack {
                            Picker("Category", selection: $manualCategory) {
                                ForEach(PlaceholderCategory.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                            }
                            .labelsHidden()
                            Button("Flag Everywhere", action: addManual).disabled(manualText.trimmingCharacters(in: .whitespaces).count < 2)
                        }
                        Text("Flags every occurrence in this transcript.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                GroupBox("Placeholders (\(result.entries.count))") {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(Set(result.entries.map(\.placeholder))).sorted(), id: \.self) { p in
                            let originals = result.entries.filter { $0.placeholder == p }.map(\.originalText)
                            HStack(alignment: .top) {
                                Text(p).font(.caption.monospaced())
                                Text(originals.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text("This list never leaves this Mac.").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                confirmBox(leaks: leaks)
            }
            .padding(14)
        }
    }

    private func confirmBox(leaks: [PublishCheck.Leak]) -> some View {
        let remaining = session.unacknowledged.count
        return GroupBox("Before Publishing") {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(session.flags.count) flagged spans", systemImage: "flag")
                CautionLabel(
                    remaining == 0 ? "All “not checked” turns acknowledged" : "\(remaining) “not checked” turns to acknowledge",
                    systemImage: remaining == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    tint: remaining == 0 ? .green : .orange
                )
                if !leaks.isEmpty {
                    CautionLabel("Original text still appears \(leaks.count)×:", systemImage: "xmark.octagon.fill", tint: .red)
                    ForEach(PublishCheck.leakedTexts(leaks), id: \.text) { leak in
                        HStack {
                            Text("“\(leak.text)”").font(.caption)
                            Spacer()
                            Button("Flag as \(leak.category.rawValue.capitalized)") {
                                flagEverywhere(leak.text, category: leak.category)
                            }
                            .controlSize(.small)
                        }
                    }
                }
                Text("Publishing shares the anonymized transcript with this project’s collaborators. Later edits are not checked for identifiers.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private func addManual() {
        flagEverywhere(manualText.trimmingCharacters(in: .whitespacesAndNewlines), category: manualCategory)
        manualText = ""
    }

    private func flagEverywhere(_ needle: String, category: PlaceholderCategory) {
        guard needle.count >= 2 else { return }
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let lead = needle.first!.isLetter || needle.first!.isNumber ? #"\b"# : ""
        let trail = needle.last!.isLetter || needle.last!.isNumber ? #"\b"# : ""
        guard let re = try? NSRegularExpression(pattern: lead + escaped + trail, options: [.caseInsensitive]) else { return }
        for (i, t) in session.raw.enumerated() {
            for m in re.matches(in: t.text, range: NSRange(location: 0, length: (t.text as NSString).length)) {
                session.addFlag(turn: i, range: m.range, category: category)
            }
        }
        // A title containing the text is also a leak; clear it from the title.
        if session.title.range(of: needle, options: .caseInsensitive) != nil {
            session.title = session.title.replacingOccurrences(of: needle, with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespaces)
        }
    }

    private func color(_ c: PlaceholderCategory) -> NSColor {
        switch c {
        case .person: .systemRed
        case .place: .systemBlue
        case .organization: .systemPurple
        case .other: .systemOrange
        }
    }
}

struct FlagChips: View {
    let session: AnonymizationSession
    let flags: [Flag]
    let text: String

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(flags) { f in
                Menu {
                    ForEach(PlaceholderCategory.allCases, id: \.self) { c in
                        Button(c.rawValue.capitalized) { session.editFlag(f.id, category: c) }
                    }
                    Divider()
                    Button("Remove Flag", role: .destructive) { session.removeFlag(f.id) }
                } label: {
                    Text("\((text as NSString).substring(with: f.range)) · \(f.category.rawValue)")
                        .font(.caption)
                }
                .menuStyle(.button)
                .fixedSize()
                .help("Found by: " + f.sources.map(\.rawValue).sorted().joined(separator: ", ") + ". Click to change the category or remove the flag.")
            }
        }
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
