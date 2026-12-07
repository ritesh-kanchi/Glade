import GladeStore
import SwiftUI

/// How a foldable's fold (the iPhone Duo's inner display) shapes the
/// workspace. Decided by which way the fold runs, from its reserved region,
/// not by device model; the hinge only says whether the phone is propped
/// half-open. Everywhere without a fold this is `.none`. Rects are global.
enum FoldLayout: Equatable {
    case none
    /// The fold runs top to bottom: the sidebar (or inspector) and the
    /// transcript meet at it. `container` is the window's size.
    case columns(fold: CGRect, container: CGSize)
    /// The fold runs side to side: the transcript above it, the controls
    /// below. `propped` when half-open, standing like a laptop.
    case stacked(fold: CGRect, propped: Bool)

    enum Hinge { case unknown, closed, partiallyOpen, fullyOpen }

    /// The design's table: no fold (or closed) → none; a fold taller than
    /// wide → columns split on it; wider than tall → stacked above and below it.
    static func resolve(divisions: [CGRect], container: CGSize, hinge: Hinge) -> FoldLayout {
        guard hinge != .closed, let fold = divisions.first, !fold.isNull else { return .none }
        if fold.height >= fold.width {
            return .columns(fold: fold, container: container)
        }
        return .stacked(fold: fold, propped: hinge == .partiallyOpen)
    }

    var isStacked: Bool {
        if case .stacked = self { return true }
        return false
    }

    /// Which layout, ignoring exact geometry (changes rebuild the transcript).
    var kind: Int {
        switch self {
        case .none: 0
        case .columns: 1
        case .stacked: 2
        }
    }
}

extension EnvironmentValues {
    /// The fold layout of the window this view is in.
    @Entry var foldLayout: FoldLayout = .none
}

/// Reads the fold (reserved `.division` regions, in global coordinates) and
/// the hinge, and publishes `\.foldLayout` to the content. Does nothing
/// before iOS 27.1.
struct FoldReader: ViewModifier {
    @State private var divisions: [CGRect] = []
    @State private var container: CGSize = .zero
    @State private var hinge: FoldLayout.Hinge = .unknown

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content
                .environment(\.foldLayout, FoldLayout.resolve(divisions: divisions, container: container, hinge: hinge))
                #if DEBUG
                    // A forced posture stands in for the open inner display,
                    // which is regular width.
                    .modifier(ForcedRegularWidth(isOn: DebugDemo.forcedPosture != nil))
                #endif
                .background {
                    GeometryReader { proxy in
                        let frames = Self.divisions(proxy)
                        Color.clear
                            .onChange(of: frames, initial: true) { _, new in
                                divisions = new
                                container = proxy.size
                                #if DEBUG
                                    DebugDemo.logFold(size: proxy.size, divisions: new)
                                #endif
                            }
                            .onChange(of: proxy.size) { container = proxy.size }
                    }
                }
                .onHingeChange { _, new in
                    #if DEBUG
                        if DebugDemo.forcedPosture != nil { return }
                    #endif
                    hinge = Self.hinge(new.hinge?.status)
                }
                #if DEBUG
                    .onAppear {
                        if DebugDemo.forcedPosture == "propped" { hinge = .partiallyOpen }
                    }
                #endif
        } else {
            content
        }
    }

    /// The active folds, converted from the reader's space to global.
    @available(iOS 27.1, *)
    private static func divisions(_ proxy: GeometryProxy) -> [CGRect] {
        let origin = proxy.frame(in: .global).origin
        let local: [CGRect]
        #if DEBUG
            // `-GladeDemoPosture columns|stacked|propped`: a fold down the
            // middle, for screenshots (the simulator has no hinge control).
            switch DebugDemo.forcedPosture {
            case "columns": local = [CGRect(x: proxy.size.width / 2 - 10, y: 0, width: 20, height: proxy.size.height)]
            case "stacked", "propped":
                local = [CGRect(x: 0, y: proxy.size.height / 2 - 10, width: proxy.size.width, height: 20)]
            default: local = proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame)
            }
        #else
            local = proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame)
        #endif
        return local.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    @available(iOS 27.1, *)
    private static func hinge(_ status: DeviceHinge.Status?) -> FoldLayout.Hinge {
        guard let status else { return .unknown }
        if status == .closed { return .closed }
        if status == .partiallyOpen { return .partiallyOpen }
        if status == .fullyOpen { return .fullyOpen }
        return .unknown
    }
}

#if DEBUG
    private struct ForcedRegularWidth: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn { content.environment(\.horizontalSizeClass, .regular) } else { content }
        }
    }
#endif

/// The half below a side-to-side fold: playback (larger when the phone is
/// propped on a table) and the selection's codes, so the transcript keeps
/// the upright half.
struct FoldControls: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    let transcript: Transcript
    let propped: Bool

    var body: some View {
        let _ = app.changeToken  // a recording attached later shows up
        VStack(spacing: 0) {
            if app.hasAudio(transcript) {
                PlaybackBar(transcript: transcript)
                    // Propped half-open, the controls sit on the table: at
                    // least this large (never smaller than the reader's size).
                    .dynamicTypeSize(propped ? .accessibility1...DynamicTypeSize.accessibility5 : .xSmall...DynamicTypeSize.accessibility5)
                    // Its natural height; the selection list takes the rest.
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            SelectionInspector()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        // Not floating over the transcript here: nothing to keep clear.
        .onAppear { model.playbackBarHeight = 0 }
    }
}
