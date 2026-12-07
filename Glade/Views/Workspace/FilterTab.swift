import Charts
import CoreData
import GladeCodebook
import GladeStore
import SwiftUI

/// Filter tab sidebar: pick several codes, how they combine, and whose codings.
struct FilterSidebar: View {
    @Environment(WorkspaceModel.self) private var model
    @State private var search = ""

    var body: some View {
        @Bindable var model = model
        _ = model.app.changeToken
        let codes = model.project.activeCodes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        let coders = Array(Set(model.project.codes.flatMap(\.codings).filter { model.isVisible($0) }.map(\.coderID))).sorted()
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Match", selection: $model.filterMatch) {
                    Text("Any Code").tag(ExcerptQuery.Match.any)
                    Text("All Codes").tag(ExcerptQuery.Match.all)
                }
                .pickerStyle(.segmented)
                .help("Any: text with at least one selected code. All: text where every selected code overlaps.")
                Text(model.filterMatch == .any
                    ? "Excerpts with at least one selected code."
                    : "Text where all selected codes overlap.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Coded by", selection: $model.filterCoder) {
                    Text("Everyone").tag(String?.none)
                    Divider()
                    ForEach(coders, id: \.self) { Text(model.app.identity.displayName(for: $0)).tag(Optional($0)) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            List {
                Section(model.filterCodes.isEmpty ? "Codes" : "Codes (\(model.filterCodes.count) selected)") {
                    ForEach(codes, id: \.objectID) { code in
                        let count = code.codings.filter { model.isVisible($0) }.count
                        Toggle(isOn: Binding(
                            get: { model.filterCodes.contains(code.objectID) },
                            set: { on in
                                if on { model.filterCodes.insert(code.objectID) } else { model.filterCodes.remove(code.objectID) }
                            }
                        )) {
                            HStack(spacing: 6) {
                                CodeSwatch(code: code, size: 9)
                                Text(code.name).lineLimit(1)
                                Spacer()
                                Text("\(count)")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityValue("\(count) codings")
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if codes.isEmpty {
                    Text("No matching codes").font(.callout).foregroundStyle(.secondary)
                }
            }
            // The list scrolls under the bar, with the system scroll-edge effect.
            .safeAreaBar(edge: .bottom) {
                HStack {
                    Button("Clear Selection") { model.filterCodes = [] }
                        .buttonStyle(.borderless)
                        .disabled(model.filterCodes.isEmpty)
                    Spacer()
                    Text("\(model.filterCodes.count) of \(model.project.activeCodes.count) selected")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Find Codes")
        // A coder can drop out of the list (their last coding removed, or the
        // view switched to your codings only); don't keep filtering by them.
        .onChange(of: coders, initial: true) { _, list in
            if let c = model.filterCoder, !list.contains(c) { model.filterCoder = nil }
        }
    }
}

/// Filter tab detail: how the selected codes overlap, and the excerpts that match.
struct FilterResultsView: View {
    @Environment(WorkspaceModel.self) private var model

    var body: some View {
        _ = model.app.changeToken
        let moc = model.app.controller.viewContext
        let codes = Set(model.filterCodes.compactMap { try? moc.existingObject(with: $0) as? Code }.filter { !$0.isDeleted })
        let query = ExcerptQuery(
            codes: codes, match: model.filterMatch, coders: model.filterCoder.map { [$0] })
        if codes.isEmpty {
            return AnyView(
                ContentUnavailableView(
                    "Choose Codes to Filter By", systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Check one or more codes in the sidebar to see every excerpt they cover. Choose All Codes to find text where codes co-occur.")))
        }
        let breakdown = query.overlapBreakdown(in: model.project) { model.isVisible($0) }
        let picked = breakdown.first { $0.id == model.filterCombination }
        let matches = picked?.regions ?? query.run(in: model.project) { model.isVisible($0) }
        let names = codes.map(\.name).sorted().joined(separator: model.filterMatch == .all ? " + " : ", ")
        return AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        let count = Text("\(matches.count) excerpt\(matches.count == 1 ? "" : "s")").bold()
                        let detail: String = (picked.map { "text carrying exactly \($0.label)" }
                            ?? ((model.filterMatch == .all ? "text carrying all of " : "text carrying any of ") + names))
                            + (model.filterCoder.map { ", coded by \(model.app.identity.displayName(for: $0))" } ?? "")
                        Text("\(count) · \(detail)")
                            .font(.headline.weight(.regular))
                        if model.viewMode == .individual {
                            HStack(spacing: 6) {
                                Label("Showing your codings only.", systemImage: "person")
                                Button("Show All Coders") { model.viewMode = .all }
                                    .buttonStyle(.link)
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if codes.count > 1, !breakdown.isEmpty {
                        OverlapChart(combinations: breakdown)
                    }
                    ExcerptList(matches: matches, emptyText: model.filterMatch == .all
                        ? "No text carries all of these codes. Try Any Code."
                        : "No excerpts match.")
                }
                .padding(24)
                .frame(maxWidth: 860, alignment: .leading)
            })
    }
}

/// A horizontal bar per combination of the selected codes, sized by how many
/// stretches of text carry exactly that combination. One series, so one
/// color and no legend; hovering shows the count, clicking a bar narrows the
/// excerpt list below to that combination (the list is the table view).
struct OverlapChart: View {
    @Environment(WorkspaceModel.self) private var model
    let combinations: [OverlapCombination]
    @State private var hovered: String?

    private static let maxBars = 12

    var body: some View {
        let shown = Array(combinations.prefix(Self.maxBars))
        let hidden = combinations.count - shown.count
        let picked = model.filterCombination
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Overlap").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Excerpts by the exact codes they carry")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                // The keyboard and VoiceOver route to the same choice as clicking a bar.
                Picker("Show", selection: Binding(get: { model.filterCombination }, set: { model.filterCombination = $0 })) {
                    Text("All Excerpts").tag(String?.none)
                    Divider()
                    ForEach(combinations) { c in
                        Text("\(c.label) (\(c.count))").tag(Optional(c.id))
                    }
                }
                .frame(maxWidth: 220)
                .controlSize(.small)
            }
            Chart(shown) { combo in
                BarMark(
                    x: .value("Excerpts", combo.count),
                    y: .value("Codes", combo.label),
                    height: .fixed(14)
                )
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(Color.accentColor.opacity(picked == nil || picked == combo.id ? 1 : 0.3))
                // The combination's name above its bar: long names never squeeze the plot.
                .annotation(position: .top, alignment: .leading, spacing: 3) {
                    Text(combo.label)
                        .font(.callout)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                    // Counts stay visible (a short list, and hover isn't
                    // available to keyboard or VoiceOver users); hovering
                    // spells it out.
                    Text(hovered == combo.id ? "\(combo.count) excerpt\(combo.count == 1 ? "" : "s")" : "\(combo.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(hovered == combo.id ? Color.primary : Color.secondary)
                }
                .accessibilityLabel(combo.label)
                .accessibilityValue("\(combo.count) excerpts")
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color(nsColor: .separatorColor))
                    AxisValueLabel().foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point): hovered = combination(at: point, proxy, geo, in: shown)?.id
                            case .ended: hovered = nil
                            }
                        }
                        .onTapGesture { point in
                            guard let c = combination(at: point, proxy, geo, in: shown) else { return }
                            model.filterCombination = picked == c.id ? nil : c.id
                        }
                }
            }
            .frame(height: CGFloat(shown.count) * 40 + 24)
            .help("Click a bar to show only those excerpts")
            if hidden > 0 {
                Text("\(hidden) smaller combination\(hidden == 1 ? "" : "s") not shown")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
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
