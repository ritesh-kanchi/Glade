import GladeStore
import SwiftUI
import UIKit

// MARK: - Accent colors

extension ProjectAccent {
    var uiColor: UIColor {
        switch self {
        case .glade: UIColor(named: "AccentColor") ?? .systemGreen
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .teal: .systemTeal
        case .graphite: .systemGray
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    /// Light accents need dark marks (a checkmark, the card's leaf) on top.
    var onAccent: Color { self == .yellow ? .black.opacity(0.75) : .white }

    /// A colored dot for menus, which otherwise draw symbols in one color.
    var menuImage: UIImage {
        UIImage(systemName: "circle.fill")?.withTintColor(uiColor, renderingMode: .alwaysOriginal) ?? UIImage()
    }
}

extension View {
    /// Tints a project's screens with its accent. Reads `changeToken` so a
    /// recolor (here or synced from another device) shows at once.
    func projectTint(_ project: Project, app: AppModel) -> some View {
        _ = app.changeToken
        // A delete that has been saved or merged leaves `isDeleted` false but
        // the context nil; reading an attribute then can crash.
        let gone = project.isDeleted || project.managedObjectContext == nil
        return tint(gone ? ProjectAccent.glade.color : project.accent.color)
    }
}

// MARK: - Project card

/// One project on the home screen: an accent band (with a sharing badge when
/// shared), the name, its counts, and the model policy.
struct ProjectCard: View {
    static let cornerRadius: CGFloat = 22

    let project: Project
    var shareState: ShareState = .notShared
    @ScaledMetric(relativeTo: .title) private var bandHeight: CGFloat = 76

    private var isShared: Bool { shareState == .sharedByMe || shareState == .sharedWithMe }

    var body: some View {
        let accent = project.accent
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(accent.color.gradient)
                .frame(height: bandHeight)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "leaf.fill")
                        .font(.title2)
                        .foregroundStyle(accent.onAccent)
                        .padding(16)
                        .accessibilityHidden(true)
                }
                .overlay(alignment: .topTrailing) {
                    if isShared {
                        Label(shareState.title, systemImage: shareState.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.15), in: .capsule)
                            .padding(12)
                    }
                }
            VStack(alignment: .leading, spacing: 12) {
                Text(project.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 20) { stats }
                    VStack(alignment: .leading, spacing: 6) { stats }
                }
                if project.modelPolicy != .onDeviceOnly {
                    Label(Self.policyLabel(project.modelPolicy), systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: Self.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: Self.cornerRadius).strokeBorder(.primary.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var stats: some View {
        let codings = project.codes.reduce(0) { $0 + $1.codings.count }
        stat(project.transcripts.count, "Transcripts")
        stat(project.activeCodes.count, "Codes")
        stat(codings, "Codings")
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value, format: .number)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label.lowercased())")
    }

    static func policyLabel(_ p: ModelPolicy) -> String {
        switch p {
        case .onDeviceOnly: "On-device only"
        case .codebookOnly: "Codebook only"
        case .outsideModelAllowed: "Outside model allowed"
        }
    }
}

/// Cards sink slightly while pressed.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

// MARK: - Accent picker

/// A row of color swatches (Project Settings).
struct AccentPicker: View {
    @Binding var selection: ProjectAccent
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 30

    var body: some View {
        // One row when it fits; a grid at large text sizes or in narrow sheets.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { swatches }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 6), spacing: 6)], spacing: 6) { swatches }
        }
        .padding(.vertical, 4)
    }

    private var swatches: some View {
        ForEach(ProjectAccent.allCases) { accent in
            let picked = selection == accent
            Button {
                selection = accent
            } label: {
                Circle()
                    .fill(accent.color.gradient)
                    .frame(width: size, height: size)
                    .overlay {
                        if picked {
                            Image(systemName: "checkmark")
                                .font(.footnote.bold())
                                .foregroundStyle(accent.onAccent)
                        }
                    }
                    .padding(3)
                    .overlay(Circle().strokeBorder(picked ? accent.color : .clear, lineWidth: 2))
                    .touchTarget(vertical: 4, horizontal: 4)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(accent.name)
            .accessibilityAddTraits(picked ? .isSelected : [])
        }
    }
}

/// A Color submenu for a project's context menu.
struct AccentMenu: View {
    let current: ProjectAccent
    let choose: (ProjectAccent) -> Void

    var body: some View {
        Menu {
            Picker("Color", selection: Binding(get: { current }, set: choose)) {
                ForEach(ProjectAccent.allCases) { accent in
                    Label {
                        Text(accent.name)
                    } icon: {
                        Image(uiImage: accent.menuImage)
                    }
                    .tag(accent)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Color", systemImage: "paintpalette")
        }
    }
}

// MARK: - Glade Settings

extension FocusedValues {
    /// Shows the scene's Glade Settings sheet (Glade > Settings…, ⌘,).
    @Entry var gladeSettings: Binding<Bool>?
}

/// Presents Glade Settings with a Done button.
struct GladeSettingsSheet: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            NavigationStack {
                GladeSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isPresented = false } }
                    }
            }
        }
    }
}

/// Settings for Glade on this iPad, across every project: transcript text
/// size and the outside model.
struct GladeSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(TranscriptPrefs.textScaleKey) private var textScale = TranscriptPrefs.defaultScale

    var body: some View {
        Form {
            Section {
                textSizeControl
                preview
                Button("Default Size") { textScale = TranscriptPrefs.defaultScale }
                    .disabled(textScale == TranscriptPrefs.defaultScale)
            } header: {
                Text("Transcript Text Size")
            } footer: {
                Text("Applies to every transcript on \(DeviceNoun.this), on top of the system text size. With a keyboard, ⌘+ and ⌘− also change it.")
            }
            Section {
                NavigationLink {
                    DeviceModelSettingsView()
                } label: {
                    LabeledContent("Outside Model", value: outsideModelSummary)
                }
            } header: {
                Text("Assistant")
            } footer: {
                Text("Used only in projects whose policy allows an outside model.")
            }
        }
        .navigationTitle("Glade Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var stepIndex: Binding<Double> {
        Binding(
            get: { Double(TranscriptPrefs.scales.firstIndex { $0 >= textScale - 0.001 } ?? 1) },
            set: { textScale = TranscriptPrefs.scales[Int($0.rounded())] })
    }

    private var textSizeControl: some View {
        HStack(spacing: 14) {
            Button {
                textScale = TranscriptPrefs.step(textScale, by: -1)
            } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .disabled(textScale <= TranscriptPrefs.scales.first!)
            .accessibilityLabel("Make Text Smaller")
            Slider(value: stepIndex, in: 0...Double(TranscriptPrefs.scales.count - 1), step: 1)
                .accessibilityLabel("Text size")
                .accessibilityValue("\(Int((textScale * 100).rounded())) percent")
            Button {
                textScale = TranscriptPrefs.step(textScale, by: 1)
            } label: {
                Image(systemName: "textformat.size.larger").imageScale(.large)
            }
            .disabled(textScale >= TranscriptPrefs.scales.last!)
            .accessibilityLabel("Make Text Bigger")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    /// A sample turn, sized the way the transcript sizes its text.
    private var preview: some View {
        _ = typeSize
        let body = UIFont.preferredFont(forTextStyle: .body).pointSize * textScale
        let header = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 13 * textScale)
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "PARTICIPANT · 00:04:12")
                .font(.system(size: header.rounded(), weight: .semibold))
                .foregroundStyle(.secondary)
            Text("I usually export everything to a spreadsheet first, then sort it by hand.")
                .font(.system(size: body.rounded()))
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview")
        .animation(.snappy, value: textScale)
    }

    private var outsideModelSummary: String {
        let s = app.deviceSettings.settings()
        return s.outsideModelName.isEmpty ? "Off" : s.outsideModelName
    }
}
