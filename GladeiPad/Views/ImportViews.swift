import GladeAnonymize
import GladeImport
import GladeModels
import GladeStore
import SwiftUI
import UniformTypeIdentifiers

/// Import → (audio: transcribe + separate speakers → cleanup) → detect → review
/// → confirm → publish (CUJ 1, G2, G3). Everything before Publish happens on
/// this iPad only.
struct ImportFlowView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize

    enum Step { case choose, transcribing, cleanup, detecting, review }

    @State private var step: Step = .choose
    @State private var title = ""
    @State private var picker: [UTType]?
    @State private var speakerCount = 2
    @State private var stage: AudioImporter.Stage = .copying
    @State private var stageProgress = 0.0
    @State private var progress = (0, 0)
    @State private var cleanup: CleanupSession?
    @State private var media: Publisher.Media?
    @State private var session: AnonymizationSession?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var confirmCancel = false

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .choose: chooseStep
                case .transcribing: transcribingStep
                case .cleanup:
                    if let cleanup, let media {
                        CleanupView(
                            session: cleanup,
                            audioURL: app.controller.rawMediaDirectory.appending(path: media.relativePath))
                    }
                case .detecting: detectingStep
                case .review:
                    if let session {
                        AnonymizeReviewView(session: session)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if step == .choose { cancel() } else { confirmCancel = true }
                    }
                }
                if step == .cleanup, let cleanup {
                    ToolbarItem(placement: .confirmationAction) {
                        // Short on a phone, so the step's title keeps its place.
                        Button(hSize == .compact ? "Continue" : "Continue to Privacy Check") { detect(cleanup.turns) }
                            // Tinted toolbar glass, not a capsule inside the toolbar's glass.
                            .buttonStyle(.glassProminent)
                    }
                }
                if step == .review, let session {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(hSize == .compact ? "Publish" : "Confirm and Publish", action: publish)
                            // Tinted toolbar glass, not a capsule inside the toolbar's glass.
                            .buttonStyle(.glassProminent)
                            .disabled(!session.unacknowledged.isEmpty || !session.leaks.isEmpty)
                            .accessibilityHint("Shares the anonymized transcript with this project’s collaborators")
                    }
                }
            }
        }
        .presentationSizing(.page)
        .interactiveDismissDisabled(step != .choose)
        .fileImporter(
            isPresented: Binding(get: { picker != nil }, set: { if !$0 { picker = nil } }),
            allowedContentTypes: picker ?? [.plainText]
        ) { result in
            let audio = picker != [.plainText]
            picker = nil
            switch result {
            case .success(let url): audio ? importAudio(url) : loadText(url)
            case .failure(let e): error = e.localizedDescription
            }
        }
        .confirmationDialog("Discard This Import?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard Import", role: .destructive) { cancel() }
        } message: {
            Text("The copied recording and any cleanup or review work are removed from \(DeviceNoun.this).")
        }
        #if DEBUG
            .task {
                guard DebugDemo.isEnabled, step == .choose else { return }
                if model.demoAudioMode == "full", let url = app.sampleRecordingURL {
                    importAudio(url)
                } else if model.demoAudioMode == "diarize", let url = app.sampleRecordingURL {
                    demoDiarizationOnly(url)
                } else if let url = app.sampleInterviewURL {
                    loadText(url)
                }
            }
            .onChange(of: step, initial: true) { if error == nil { model.demoImportStep = "\(step)" } }
            .onChange(of: error) { if let error { model.demoImportStep = "error: \(error)" } }
            .onDisappear { model.demoImportStep = "" }
        #endif
        .alert("Couldn’t Import the Interview", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .onDisappear {
            task?.cancel()
            app.player.stop()
        }
        // A file dropped on the workspace: start with it.
        .task {
            guard step == .choose, let url = model.pendingImportURL else { return }
            model.pendingImportURL = nil
            start(with: url)
        }
    }

    /// Starts importing a chosen or dropped file by its type.
    private func start(with url: URL) {
        switch WorkspaceModel.importKind(of: url) {
        case .audio:
            if app.assets.isSpeechReady { importAudio(url) }
        case .text: loadText(url)
        case nil: error = "Glade imports recordings and plain-text (.txt) transcripts."
        }
    }

    private var navigationTitle: String {
        switch step {
        case .choose: "Import Interview"
        case .transcribing: "Transcribing"
        case .cleanup: "Clean Up the Transcript"
        case .detecting: "Checking for Identifiers"
        case .review: "Review Before Sharing"
        }
    }

    // MARK: Choose

    private var chooseStep: some View {
        Form {
            Section {
                Picker("Speakers", selection: $speakerCount) {
                    Text("Detect Automatically").tag(0)
                    ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
                }
                Button {
                    picker = [.audio, .mpeg4Movie, .quickTimeMovie]
                } label: {
                    Label("Choose Recording…", systemImage: "waveform")
                }
                .disabled(!app.assets.isSpeechReady)
                if let url = app.sampleRecordingURL {
                    Button {
                        importAudio(url)
                    } label: {
                        Label("Use Sample Recording", systemImage: "waveform.badge.magnifyingglass")
                    }
                    .disabled(!app.assets.isSpeechReady)
                }
                speechStatus
            } header: {
                Label("Recording", systemImage: "mic")
            } footer: {
                Text("Glade transcribes the recording and separates speakers on \(DeviceNoun.this). Nothing is uploaded. If you know how many people spoke (2 for a one-on-one interview), Glade separates them more reliably.")
            }

            Section {
                Button {
                    picker = [.plainText]
                } label: {
                    Label("Choose Text File…", systemImage: "doc.text")
                }
                if let url = app.sampleInterviewURL {
                    Button {
                        loadText(url)
                    } label: {
                        Label("Use Synthetic Sample Interview", systemImage: "text.document")
                    }
                }
            } header: {
                Label("Text Transcript", systemImage: "doc.plaintext")
            } footer: {
                Text("A UTF-8 .txt file. Lines like “Interviewer: …” start a new speaker turn.")
            }

            Section {
                Label(
                    "Audio, the original text, and the placeholder list stay on \(DeviceNoun.this). Only the anonymized transcript you confirm is shared.",
                    systemImage: "lock.shield"
                )
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .dropDestination(for: DroppedFile.self) { files, _ in
            if let file = files.first { start(with: file.url) }
        }
    }

    @ViewBuilder private var speechStatus: some View {
        switch app.assets.speechState {
        case .ready: EmptyView()
        case .checking:
            Label("Checking speech files…", systemImage: "hourglass").foregroundStyle(.secondary)
        case .downloading:
            Label(AssetInstaller.notice, systemImage: "arrow.down.circle").foregroundStyle(.secondary)
        case .failed(let why):
            CautionLabel(why)
        }
    }

    // MARK: Progress steps

    private var transcribingStep: some View {
        VStack(spacing: 16) {
            ProgressView(value: stageProgress) {
                Text(stageText).font(.headline)
            }
            .frame(maxWidth: 360)
            Text("On \(DeviceNoun.this) only: speech recognition by Apple, speaker separation by bundled models.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
        }
        .padding()
    }

    private var stageText: String {
        switch stage {
        case .copying: "Preparing the recording…"
        case .transcribing: "Transcribing…"
        case .separatingSpeakers: "Separating speakers…"
        case .aligning: "Building speaker turns…"
        }
    }

    private var detectingStep: some View {
        VStack(spacing: 16) {
            ProgressView(value: Double(progress.0), total: Double(max(progress.1, 1))) {
                Text("Checking \(progress.1) turns for possible identifiers on \(DeviceNoun.this)…")
            }
            .frame(maxWidth: 360)
            Text(ModelProvider.isAppleIntelligenceAvailable
                ? "Name tagger, patterns, and the on-device model."
                : "Apple Intelligence is unavailable: name tagger and patterns only; every turn will be marked “not checked”.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
        }
        .padding()
    }

    // MARK: Actions

    private func loadText(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let raw = try TextImporter.read(url)
            title = "Interview \(model.project.transcripts.count + 1)"
            detect(raw)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importAudio(_ url: URL) {
        title = "Interview \(model.project.transcripts.count + 1)"
        stage = .copying
        stageProgress = 0
        step = .transcribing
        let importer = AudioImporter(rawMediaDirectory: app.controller.rawMediaDirectory)
        let count = speakerCount == 0 ? nil : speakerCount
        task = Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let result = try await importer.importAudio(url, speakerCount: count) { stage, value in
                    Task { @MainActor in
                        self.stage = stage
                        self.stageProgress = value
                    }
                }
                // Cancelled while this was running: the sheet is gone, so nothing
                // would publish or discard the copied recording later.
                if Task.isCancelled {
                    importer.discard(result.relativePath)
                    return
                }
                media = Publisher.Media(relativePath: result.relativePath, duration: result.duration)
                cleanup = CleanupSession(turns: result.turns)
                step = .cleanup
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
                step = .choose
            }
        }
    }

    private func detect(_ raw: [RawTurn]) {
        app.player.stop()
        step = .detecting
        progress = (0, raw.count)
        let title = title
        let indirect = ModelProvider.isAppleIntelligenceAvailable ? IndirectIdentifierDetector() : nil
        task = Task {
            let output = await Anonymizer(indirect: indirect).run(raw) { done, total in
                Task { @MainActor in progress = (done, total) }
            }
            let s = AnonymizationSession(title: title, raw: raw, detection: output)
            s.startReview()
            session = s
            step = .review
        }
    }

    private func publish() {
        guard let session else { return }
        do {
            try session.confirm()
            guard let ctx = model.ctx else { return }
            let t = try Publisher(ctx).publish(session, into: model.project, media: media)
            media = nil  // now owned by the transcript
            model.transcript = t
            model.selection = nil
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    #if DEBUG
        /// Demo only: runs the bundled speaker-separation models on the sample
        /// recording without transcription (the Simulator has no on-device
        /// speech model), so the cleanup step can be checked. Turn text is a
        /// placeholder, never a transcript.
        private func demoDiarizationOnly(_ url: URL) {
            title = "Interview \(model.project.transcripts.count + 1)"
            stage = .separatingSpeakers
            stageProgress = 0
            step = .transcribing
            let dir = app.controller.rawMediaDirectory
            task = Task {
                let started = Date()
                do {
                    let relativePath = "\(UUID().uuidString).wav"
                    let copy = dir.appending(path: relativePath)
                    try FileManager.default.copyItem(at: url, to: copy)
                    media = Publisher.Media(relativePath: relativePath, duration: 63)
                    let segments = try await FluidDiarizer().diarize(copy, speakerCount: 2)
                    var turns: [RawTurn] = []
                    for s in segments.sorted(by: { $0.start < $1.start }) {
                        let label = s.speaker
                        if var last = turns.last, last.speakerLabel == label {
                            last.endTime = s.end
                            turns[turns.count - 1] = last
                        } else {
                            turns.append(RawTurn(speakerLabel: label, text: "", startTime: s.start, endTime: s.end))
                        }
                    }
                    for i in turns.indices {
                        turns[i].text = String(
                            format: "[Demo: speaker separation only, %.1f–%.1f s. The Simulator has no on-device transcription.] First sentence here. Second sentence here.",
                            turns[i].startTime ?? 0, turns[i].endTime ?? 0)
                    }
                    let summary = "diarized \(segments.count) segments, \(turns.count) turns, \(Set(segments.map(\.speaker)).count) speakers in \(Int(Date().timeIntervalSince(started))) s"
                    try? summary.write(
                        to: DebugDemo.dir.appending(path: "diarize-result.txt"), atomically: true, encoding: .utf8)
                    cleanup = CleanupSession(turns: turns)
                    step = .cleanup
                } catch {
                    self.error = "Speaker separation in demo: \(error.localizedDescription)"
                    step = .choose
                }
            }
        }
    #endif

    /// Stops any work and removes a copied recording that was never published.
    private func cancel() {
        task?.cancel()
        app.player.stop()
        if let media {
            AudioImporter(rawMediaDirectory: app.controller.rawMediaDirectory).discard(media.relativePath)
            self.media = nil
        }
        dismiss()
    }
}

/// The upload privacy review (G3) for iPad: flagged spans with categories,
/// "not checked" turns to acknowledge, the anonymized preview, manual flags,
/// speaker roles, placeholders, and Confirm (blocked while identifiers remain).
struct AnonymizeReviewView: View {
    @Bindable var session: AnonymizationSession

    @State private var showAnonymized = false
    @State private var manualText = ""
    @State private var manualCategory: PlaceholderCategory = .person
    @State private var onlyAttention = false
    /// The details (title, speakers, missed flags, placeholders) are a
    /// system inspector: a trailing column, or a sheet in compact width.
    /// Shown from the start when there's room, since the title and speaker
    /// roles need checking before publishing.
    @State private var showDetails: Bool?
    @Environment(\.horizontalSizeClass) private var hSize
    @ScaledMetric(relativeTo: .body) private var sideWidth: CGFloat = 360

    var body: some View {
        let result = session.result
        let leaks = session.leaks
        let detailsShown = showDetails ?? (hSize != .compact)
        turnList(result)
            .inspector(isPresented: Binding(get: { detailsShown }, set: { showDetails = $0 })) {
                sidePanel(result: result, leaks: leaks)
                    .inspectorColumnWidth(min: 300, ideal: min(sideWidth, 460), max: 480)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showDetails = !detailsShown
                    } label: {
                        Label(detailsShown ? "Hide Details" : "Show Details", systemImage: "sidebar.trailing")
                    }
                    .help("Title, speakers, and placeholders")
                }
            }
    }

    // MARK: Turns

    private func turnList(_ result: AnonymizationResult) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Show", selection: $showAnonymized) {
                    Text(hSize == .compact ? "With Flags" : "Original with Flags").tag(false)
                    Text(hSize == .compact ? "Preview" : "Anonymized Preview").tag(true)
                }
                .pickerStyle(.segmented)
                Toggle("Only turns needing attention", isOn: $onlyAttention)
                if hSize == .compact { publishStatus }
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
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

    /// What still stands between this review and Publish, where a phone can
    /// see it: the full checklist lives in Details, which starts hidden there.
    @ViewBuilder private var publishStatus: some View {
        let unread = session.unacknowledged.count
        let leaks = session.leaks.count
        HStack(alignment: .firstTextBaseline) {
            if unread == 0, leaks == 0 {
                CautionLabel("Ready to publish", systemImage: "checkmark.seal.fill", tint: .green)
            } else {
                CautionLabel(
                    [
                        unread > 0 ? "\(unread) turn\(unread == 1 ? "" : "s") to read" : nil,
                        leaks > 0 ? "\(leaks) identifier\(leaks == 1 ? "" : "s") still in the text" : nil,
                    ].compactMap { $0 }.joined(separator: " · "),
                    systemImage: "exclamationmark.shield.fill")
            }
            Spacer(minLength: 8)
            Button("Details") { showDetails = true }
        }
        .font(.subheadline)
    }

    private func turnRow(_ i: Int, _ turn: RawTurn, _ anon: AnonymizedTurn) -> some View {
        let notChecked = session.notChecked.contains(i)
        let acknowledged = session.acknowledged.contains(i)
        let flags = session.flags(inTurn: i)
        let label = Text(showAnonymized ? anon.speakerLabel : turn.speakerLabel)
            .font(.caption.bold()).foregroundStyle(.secondary)
        return VStack(alignment: .leading, spacing: 8) {
            if notChecked, !acknowledged {
                // One line when it fits; on a phone the button gets its own.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        label
                        Spacer()
                        CautionLabel("Not checked by the model", systemImage: "exclamationmark.shield.fill")
                            .font(.caption)
                        Button("I’ve Read This Turn") { session.acknowledge(turn: i) }
                            .buttonStyle(.bordered)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            label
                            Spacer()
                            CautionLabel("Not checked by the model", systemImage: "exclamationmark.shield.fill")
                                .font(.caption)
                        }
                        Button("I’ve Read This Turn") { session.acknowledge(turn: i) }
                            .buttonStyle(.bordered)
                    }
                }
            } else {
                HStack {
                    label
                    Spacer()
                    if notChecked {
                        CautionLabel("Not checked — acknowledged", systemImage: "checkmark.shield.fill", tint: .green)
                            .font(.caption)
                    }
                }
            }
            if showAnonymized {
                Text(anon.text).textSelection(.enabled)
            } else {
                Text(highlighted(turn.text, flags: flags)).textSelection(.enabled)
                if !flags.isEmpty {
                    FlagChips(session: session, flags: flags, text: turn.text)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10).fill(
                notChecked && !acknowledged ? Color.orange.opacity(0.08) : Color(uiColor: .secondarySystemBackground)))
    }

    private func highlighted(_ text: String, flags: [Flag]) -> AttributedString {
        var out = AttributedString(text)
        let length = (text as NSString).length
        for f in flags where f.range.end <= length {
            guard let r = Range(f.range, in: text), let ar = Range(r, in: out) else { continue }
            out[ar].backgroundColor = FlagColor.color(f.category).opacity(0.3)
        }
        return out
    }

    // MARK: Side panel

    private func sidePanel(result: AnonymizationResult, leaks: [PublishCheck.Leak]) -> some View {
        Form {
            if hSize == .compact {
                // A sheet on a phone: its own way back to the turns (an
                // inspector's toolbar items would land in the import's bar).
                Section {
                    Button("Back to Turns", systemImage: "chevron.down") { showDetails = false }
                }
            }
            Section {
                TextField("Title", text: $session.title)
            } header: {
                Text("Title")
            } footer: {
                Text("Shared with collaborators. Don’t include names.")
            }
            Section {
                ForEach(session.speakerLabels, id: \.self) { label in
                    Picker(label, selection: Binding(
                        get: { session.roles[label] ?? .interviewee },
                        set: { session.roles[label] = $0 }))
                    {
                        Text("Interviewer").tag(SpeakerRole.interviewer)
                        Text("Interviewee").tag(SpeakerRole.interviewee)
                        Text("Other").tag(SpeakerRole.other)
                    }
                }
            } header: {
                Text("Speakers")
            } footer: {
                Text("Names are replaced with generated labels such as “Participant 1”.")
            }
            Section {
                TextField("Exact text, e.g. a name or place", text: $manualText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(addManual)
                Picker("Category", selection: $manualCategory) {
                    ForEach(PlaceholderCategory.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Button("Flag Everywhere", action: addManual)
                    .disabled(manualText.trimmingCharacters(in: .whitespaces).count < 2)
            } header: {
                Text("Flag Something the Detectors Missed")
            } footer: {
                Text("Flags every occurrence in this transcript.")
            }
            Section {
                let placeholders = Array(Set(result.entries.map(\.placeholder))).sorted()
                if placeholders.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(placeholders, id: \.self) { p in
                    let originals = result.entries.filter { $0.placeholder == p }.map(\.originalText)
                    LabeledContent {
                        Text(originals.joined(separator: ", ")).font(.caption)
                    } label: {
                        Text(p).font(.caption.monospaced())
                    }
                }
            } header: {
                Text("Placeholders (\(result.entries.count))")
            } footer: {
                Text("This list never leaves \(DeviceNoun.this).")
            }
            confirmSection(leaks: leaks)
        }
    }

    private func confirmSection(leaks: [PublishCheck.Leak]) -> some View {
        let remaining = session.unacknowledged.count
        return Section {
            Label("\(session.flags.count) flagged spans", systemImage: "flag")
            CautionLabel(
                remaining == 0 ? "All “not checked” turns acknowledged" : "\(remaining) “not checked” turns to acknowledge",
                systemImage: remaining == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                tint: remaining == 0 ? .green : .orange
            )
            if remaining > 0 {
                Button("Show Only Turns Needing Attention") { onlyAttention = true }
            }
            if !leaks.isEmpty {
                CautionLabel("Original text still appears \(leaks.count)×", systemImage: "xmark.octagon.fill", tint: .red)
                ForEach(PublishCheck.leakedTexts(leaks), id: \.text) { leak in
                    HStack {
                        Text("“\(leak.text)”")
                        Spacer()
                        Button("Flag as \(leak.category.rawValue.capitalized)") {
                            flagEverywhere(leak.text, category: leak.category)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                CautionLabel("No original identifiers remain", systemImage: "checkmark.seal.fill", tint: .green)
            }
        } header: {
            Text("Before Publishing")
        } footer: {
            Text("Publishing shares the anonymized transcript with this project’s collaborators. Later edits are not checked for identifiers.")
        }
    }

    private func addManual() {
        flagEverywhere(manualText.trimmingCharacters(in: .whitespacesAndNewlines), category: manualCategory)
        manualText = ""
    }

    private func flagEverywhere(_ needle: String, category: PlaceholderCategory) {
        guard needle.count >= 2, let first = needle.first, let last = needle.last else { return }
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let lead = first.isLetter || first.isNumber ? #"\b"# : ""
        let trail = last.isLetter || last.isNumber ? #"\b"# : ""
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
}

enum FlagColor {
    static func color(_ c: PlaceholderCategory) -> Color {
        switch c {
        case .person: .red
        case .place: .blue
        case .organization: .purple
        case .other: .orange
        }
    }
}

/// One chip per flag; tap to change its category or remove it.
struct FlagChips: View {
    let session: AnonymizationSession
    let flags: [Flag]
    let text: String

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(flags) { f in
                Menu {
                    Picker("Category", selection: Binding(
                        get: { f.category },
                        set: { session.editFlag(f.id, category: $0) }))
                    {
                        ForEach(PlaceholderCategory.allCases, id: \.self) { c in
                            Text(c.rawValue.capitalized).tag(c)
                        }
                    }
                    Divider()
                    Button("Remove Flag", systemImage: "trash", role: .destructive) { session.removeFlag(f.id) }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(FlagColor.color(f.category)).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text("\(substring(f.range)) · \(f.category.rawValue)").foregroundStyle(.primary)
                        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(FlagColor.color(f.category).opacity(0.12), in: Capsule())
                    .touchTarget()
                }
                .tint(.primary)
                .hoverEffect(.highlight)
                .accessibilityHint("Found by: " + f.sources.map(\.rawValue).sorted().joined(separator: ", "))
            }
        }
    }

    private func substring(_ r: NSRange) -> String {
        let ns = text as NSString
        return r.end <= ns.length ? ns.substring(with: r) : ""
    }
}
