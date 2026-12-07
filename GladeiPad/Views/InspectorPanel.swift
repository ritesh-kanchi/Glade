import GladeCodebook
import GladeCollab
import GladeStore
import SwiftUI
import UIKit

/// The trailing inspector: the Selection panel and the team panels (Review,
/// Notes, Disagreements, Notices), switched with a segmented control at the
/// top, as on the Mac. Hidden until asked for (Details in the quick-code
/// popover, or the toolbar's Inspector button); a sheet in compact width.
struct InspectorPanel: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var model = model
        let _ = model.app.changeToken
        let counts: [InspectorTab: Int] = [
            .review: model.ctx.map { ReviewQueue($0).items(in: model.project).count } ?? 0,
            .disagreements: model.viewMode == .all ? DisagreementFinder.find(in: model.project).count : 0,
            .notices: model.ctx.map { NoticeFeed($0).notices(for: model.project).count } ?? 0,
        ]
        let content = VStack(spacing: 0) {
            HStack(spacing: 8) {
                InspectorTabBar(selection: $model.inspectorTab, counts: counts)
                if sizeClass == .compact {
                    // As a sheet it needs its own close button. Not a toolbar
                    // item: SwiftUI lifts an inspector's toolbar items into
                    // the transcript's navigation bar.
                    Button(role: .close) { model.showInspector = false }
                        .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, sizeClass == .compact ? 12 : 4)
            .padding(.bottom, 8)
            Group {
                switch model.inspectorTab {
                case .selection: SelectionInspector()
                case .review: ReviewPanel()
                case .notes: NotesPanel()
                case .disagreements: DisagreementsPanel()
                case .notices: NoticesPanel()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        if sizeClass == .compact {
            // A sheet in compact width, with a half-height stop that leaves
            // the transcript usable behind it.
            content
                .modifier(SheetCodingAlerts(isSheet: true))
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
        } else {
            // A column, closed with the toolbar's inspector button like
            // other iPad apps.
            content
        }
    }
}

/// The inspector's panel switcher: a native segmented control of symbols
/// (Liquid Glass), with the count beside a symbol when that panel has items
/// waiting. View > Inspector Panel (⌥⌘1–⌥⌘5) switches from the keyboard.
struct InspectorTabBar: View {
    @Binding var selection: InspectorTab
    let counts: [InspectorTab: Int]

    var body: some View {
        Picker("Inspector Panel", selection: $selection) {
            ForEach(InspectorTab.allCases) { tab in
                let count = counts[tab] ?? 0
                Image(uiImage: Self.segmentImage(symbol: tab.symbol, count: count))
                .accessibilityLabel(count > 0 ? "\(tab.rawValue), \(count)" : tab.rawValue)
                .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: .infinity)
    }

    /// A segment's symbol, with the count beside it when there is one. A
    /// segmented control on iOS shows either an image or a title per segment
    /// (text with an embedded symbol loses the symbol), so the two are drawn
    /// into one template image that takes the control's tint.
    static func segmentImage(symbol: String, count: Int) -> UIImage {
        let config = UIImage.SymbolConfiguration(textStyle: .body)
        let base = UIImage(systemName: symbol, withConfiguration: config) ?? UIImage()
        guard count > 0 else { return base }
        let key = "\(symbol)|\(count)|\(UIApplication.shared.preferredContentSizeCategory.rawValue)"
        if let hit = cache[key] { return hit }
        let font = UIFont.monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        let text = NSAttributedString(string: count > 99 ? "99+" : "\(count)", attributes: [.font: font, .foregroundColor: UIColor.black])
        let textSize = text.size()
        let gap: CGFloat = 4
        let size = CGSize(width: ceil(base.size.width + gap + textSize.width), height: ceil(max(base.size.height, textSize.height)))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            base.withTintColor(.black).draw(at: CGPoint(x: 0, y: (size.height - base.size.height) / 2))
            text.draw(at: CGPoint(x: base.size.width + gap, y: (size.height - textSize.height) / 2))
        }.withRenderingMode(.alwaysTemplate)
        if cache.count > 64 { cache.removeAll() }
        cache[key] = image
        return image
    }

    @MainActor private static var cache: [String: UIImage] = [:]
}
