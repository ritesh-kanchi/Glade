import GladeAnonymize
import GladeImport
import GladeModels
import GladeStore
import SwiftUI
import UniformTypeIdentifiers

/// Import → (audio: transcribe + separate speakers → cleanup) → detect → review
/// → confirm → publish (CUJ 1, G2, G3). Everything before Publish happens on
/// this Mac only.
struct ImportFlowView: View {
    @Environment(WorkspaceModel.self) private var model
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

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
        VStack(spacing: 0) {
            header
            Divider()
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
                    if let session { AnonymizeReviewView(session: session) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 900, idealWidth: 1040, minHeight: 640, idealHeight: 760)
        .confirmationDialog("Discard This Import?", isPresented: $confirmCancel) {
            Button("Discard Import", role: .destructive) { cancel() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The recording copy and your corrections on this Mac will be deleted. Nothing has been shared.")
        }
        #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: DebugSnapshot.advanceImport)) { _ in
                if step == .cleanup, let cleanup { detect(cleanup.turns) }
            }
        #endif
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
        .alert("Couldn’t Import the Interview", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        #if DEBUG
            .task {
                guard DebugSnapshot.isEnabled, step == .choose else { return }
                if DebugSnapshot.wantsAudio, let url = app.sampleRecordingURL {
                    importAudio(url)
                } else if let url = app.sampleInterviewURL {
                    loadText(url)
                }
            }
        #endif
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
    @discardableResult
    private func start(with url: URL) -> Bool {
        switch WorkspaceModel.importKind(of: url) {
        case .audio:
            guard app.assets.isSpeechReady else { return false }
            importAudio(url)
        case .text: loadText(url)
        case nil: return false
        }
        return true
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Import Interview").font(.title3.bold())
                Text("Audio, original text, and the placeholder list stay on this Mac. Only the anonymized transcript you confirm is shared.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            StepIndicator(current: stepIndex, titles: ["Choose", "Clean Up", "Privacy Check"])
        }
        .padding()
    }

    private var stepIndex: Int {
        switch step {
        case .choose: 0
        case .transcribing, .cleanup: 1
        case .detecting, .review: 2
        }
    }

    /// Sheet buttons sit at the bottom trailing edge: Cancel, then the step’s
    /// primary action as the default button.
    private var footer: some View {
        HStack(spacing: 10) {
            footerStatus
                .font(.callout)
            Spacer()
            Button("Cancel", role: .cancel) {
                if step == .cleanup || step == .review { confirmCancel = true } else { cancel() }
            }
            .keyboardShortcut(.cancelAction)
            switch step {
            case .cleanup:
                Button("Continue to Privacy Check") { if let cleanup { detect(cleanup.turns) } }
                    .keyboardShortcut(.defaultAction)
            case .review:
                Button("Confirm and Publish") { publish() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canPublish)
                    .help(canPublish
                        ? "Share the anonymized transcript with this project’s collaborators"
                        : "Acknowledge every “not checked” turn and flag any original text that remains")
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var footerStatus: some View {
        switch step {
        case .cleanup:
            if let cleanup {
                Text("\(cleanup.turns.count) turns · \(cleanup.speakerLabels.count) speakers")
                    .foregroundStyle(.secondary)
            }
        case .review:
            if let session {
                let remaining = session.unacknowledged.count
                let leaks = PublishCheck.findLeaks(in: session.result, title: session.title).count
                if leaks > 0 {
                    CautionLabel("Original text still appears \(leaks)×", systemImage: "xmark.octagon.fill", tint: .red)
                } else if remaining > 0 {
                    CautionLabel("\(remaining) “not checked” turn\(remaining == 1 ? "" : "s") to acknowledge")
                } else {
                    CautionLabel("Ready to publish", systemImage: "checkmark.circle.fill", tint: .green)
                }
            }
        default:
            EmptyView()
        }
    }

    private var canPublish: Bool {
        guard let session else { return false }
        return session.unacknowledged.isEmpty && PublishCheck.findLeaks(in: session.result, title: session.title).isEmpty
    }

    // MARK: Steps

    private var chooseStep: some View {
        HStack(alignment: .top, spacing: 28) {
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Recording", systemImage: "waveform").font(.headline)
                    Text("Glade transcribes the recording and separates speakers on this Mac. Nothing is uploaded.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("Speakers", selection: $speakerCount) {
                        Text("Detect Automatically").tag(0)
                        ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .help("If you know how many people spoke (2 for a one-on-one interview), Glade separates them more reliably.")
                    HStack {
                        Button("Choose Recording…") { picker = [.audio, .mpeg4Movie, .quickTimeMovie] }
                            .buttonStyle(.borderedProminent)
                        if let url = app.sampleRecordingURL {
                            Button("Use Sample Recording") { importAudio(url) }
                        }
                    }
                    .disabled(!app.assets.isSpeechReady)
                    speechStatus
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Text Transcript", systemImage: "doc.text").font(.headline)
                    Text("A UTF-8 .txt file. Lines like “Interviewer: …” start a new speaker turn.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Choose Text File…") { picker = [.plainText] }
                        if let url = app.sampleInterviewURL {
                            Button("Use Sample Interview") { loadText(url) }
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: 820)
        .padding(40)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            if let url = urls.first { start(with: url) }
        }
    }

    @ViewBuilder private var speechStatus: some View {
        switch app.assets.speechState {
        case .ready: EmptyView()
        case .checking: Label("Checking speech files…", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        case .downloading: Label(AssetInstaller.notice, systemImage: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
        case .failed(let why): CautionLabel(why).font(.caption)
        }
    }

    private var transcribingStep: some View {
        VStack(spacing: 14) {
            ProgressView(value: stageProgress) {
                Text(stageText)
            }
            .frame(width: 340)
            Text("On this Mac only: speech recognition by Apple, speaker separation by bundled models.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
        VStack(spacing: 14) {
            ProgressView(value: Double(progress.0), total: Double(max(progress.1, 1))) {
                Text("Checking \(progress.1) turns for possible identifiers on this Mac…")
            }
            .frame(width: 340)
            Text(ModelProvider.isAppleIntelligenceAvailable
                ? "Name tagger, patterns, and the on-device model."
                : "Apple Intelligence is unavailable: name tagger and patterns only; every turn will be marked “not checked”.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
            model.tab = .transcripts
            model.transcript = t
            model.selection = nil
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func cancel() {
        task?.cancel()
        if let media {
            AudioImporter(rawMediaDirectory: app.controller.rawMediaDirectory).discard(media.relativePath)
        }
        dismiss()
    }
}

/// Design step 5: the uploader fixes the transcript while listening — play any
/// turn, correct text, reassign a turn's speaker, move a word across a turn
/// boundary, or merge turns. Local only.
struct CleanupView: View {
    @Environment(AppModel.self) private var app
    @Bindable var session: CleanupSession
    let audioURL: URL

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Clean Up the Transcript").font(.headline)
                Text("Play a turn to check it. Fix words and speakers before the privacy check.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(session.turns.enumerated()), id: \.offset) { i, turn in
                        CleanupTurnRow(session: session, index: i, turn: turn, audioURL: audioURL)
                    }
                }
                .padding(16)
            }
        }
    }
}

struct CleanupTurnRow: View {
    @Environment(AppModel.self) private var app
    let session: CleanupSession
    let index: Int
    let turn: RawTurn
    let audioURL: URL
    @State private var text = ""

    var body: some View {
        let key = "cleanup-\(index)-\(turn.startTime ?? 0)"
        HStack(alignment: .top, spacing: 10) {
            Button {
                app.player.toggle(audioURL, from: turn.startTime ?? 0, to: turn.endTime ?? 0, key: key)
            } label: {
                Label(
                    app.player.playingKey == key ? "Stop" : "Play Turn",
                    systemImage: app.player.playingKey == key ? "stop.circle.fill" : "play.circle.fill"
                )
                .labelStyle(.iconOnly)
                .font(.title2)
            }
            .buttonStyle(.borderless)
            .help(app.player.playingKey == key ? "Stop" : "Play this turn")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Menu(turn.speakerLabel) {
                        ForEach(session.speakerLabels, id: \.self) { label in
                            Button(label) { session.setSpeaker(index, label) }
                        }
                        Button("New Speaker") {
                            session.setSpeaker(index, "Speaker \(session.speakerLabels.count + 1)")
                        }
                    }
                    .fixedSize()
                    .help("Change the speaker for this turn")
                    Text(String(format: "%@ – %@", time(turn.startTime), time(turn.endTime)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        session.moveFirstWordToPrevious(index)
                    } label: {
                        Label("Move First Word to Previous Turn", systemImage: "arrow.up.to.line").labelStyle(.iconOnly)
                    }
                    .help("Move the first word to the previous turn")
                    .disabled(index == 0)
                    Button {
                        session.moveLastWordToNext(index)
                    } label: {
                        Label("Move Last Word to Next Turn", systemImage: "arrow.down.to.line").labelStyle(.iconOnly)
                    }
                    .help("Move the last word to the next turn")
                    .disabled(index + 1 >= session.turns.count)
                    Menu {
                        let parts = session.sentences(index)
                        ForEach(Array(parts.dropLast().enumerated()), id: \.offset) { k, sentence in
                            Menu("After “\(sentence.prefix(40))\(sentence.count > 40 ? "…" : "")”") {
                                ForEach(session.speakerLabels, id: \.self) { label in
                                    Button("Rest to \(label)") { session.split(index, afterSentence: k, speaker: label) }
                                }
                                Button("Rest to New Speaker") {
                                    session.split(index, afterSentence: k, speaker: "Speaker \(session.speakerLabels.count + 1)")
                                }
                            }
                        }
                    } label: {
                        Label("Split Turn", systemImage: "scissors").labelStyle(.iconOnly)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Split this turn after a sentence")
                    .disabled(session.sentences(index).count < 2)
                    Button {
                        session.mergeWithPrevious(index)
                    } label: {
                        Label("Merge with Previous Turn", systemImage: "arrow.merge").labelStyle(.iconOnly)
                    }
                    .help("Merge with the previous turn")
                    .disabled(index == 0)
                }
                .buttonStyle(.borderless)
                TextField("Turn text", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...12)
                    .onSubmit { session.setText(index, text) }
                    .onChange(of: text) { _, new in if new != turn.text { session.setText(index, new) } }
            }
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .onAppear { text = turn.text }
        .onChange(of: turn.text) { _, new in if new != text { text = new } }
    }

    private func time(_ t: Double?) -> String {
        let s = Int(t ?? 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A compact “1 Choose › 2 Clean Up › 3 Privacy Check” indicator for the import sheet.
struct StepIndicator: View {
    let current: Int
    let titles: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(titles.enumerated()), id: \.offset) { i, title in
                if i > 0 {
                    Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(.tertiary)
                }
                Text(title)
                    .font(.caption.weight(i == current ? .semibold : .regular))
                    .foregroundStyle(i == current ? .primary : .secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(titles.count): \(titles[current])")
    }
}
