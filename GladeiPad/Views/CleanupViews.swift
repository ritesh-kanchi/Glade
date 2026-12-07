import GladeImport
import GladeStore
import SwiftUI

/// Design step 5 on iPad: the uploader fixes the transcript while listening —
/// play any turn, correct text, reassign or rename speakers, move a word across
/// a turn boundary, split, or merge turns. Local only; nothing here is shared.
struct CleanupView: View {
    @Environment(AppModel.self) private var app
    @Bindable var session: CleanupSession
    let audioURL: URL
    @State private var renaming: String?
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                ForEach(session.speakerLabels, id: \.self) { label in
                    HStack {
                        Image(systemName: "person.wave.2").foregroundStyle(.secondary)
                        Text(label)
                        Spacer()
                        Text("^[\(session.turns.filter { $0.speakerLabel == label }.count) turn](inflect: true)")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Rename…") {
                            newName = label
                            renaming = label
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Rename \(label)")
                    }
                }
            } header: {
                Text("Speakers")
            } footer: {
                Text("\(session.turns.count) turns · \(session.speakerLabels.count) speakers. Play a turn to check it, then fix words and speakers before the privacy check. Speaker names are replaced with generated labels later.")
            }

            Section("Turns") {
                ForEach(Array(session.turns.enumerated()), id: \.offset) { i, turn in
                    CleanupTurnRow(session: session, index: i, turn: turn, audioURL: audioURL)
                }
            }
        }
        .listStyle(.insetGrouped)
        .alert(
            "Rename Speaker",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let old = renaming { session.renameSpeaker(old, to: newName) }
                renaming = nil
            }
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: {
            Text("Renames this speaker in every turn.")
        }
        .overlay(alignment: .bottom) {
            if let why = app.player.lastError {
                Label("Can’t play the recording: \(why)", systemImage: "speaker.slash")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding()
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let key = "cleanup-\(index)-\(turn.startTime ?? 0)"
        let playing = app.player.playingKey == key
        HStack(alignment: .top, spacing: 12) {
            Button {
                app.player.toggle(audioURL, from: turn.startTime ?? 0, to: turn.endTime ?? 0, key: key)
            } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .hoverEffect(.highlight)
            .accessibilityLabel(playing ? "Stop" : "Play Turn")
            .accessibilityValue("\(turn.speakerLabel), \(time(turn.startTime)) to \(time(turn.endTime))")

            VStack(alignment: .leading, spacing: 8) {
                // At accessibility text sizes, and on a phone, the time moves
                // under the speaker menu.
                let header = typeSize.isAccessibilitySize || sizeClass == .compact
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 10))
                header {
                    Menu {
                        ForEach(session.speakerLabels, id: \.self) { label in
                            Button {
                                session.setSpeaker(index, label)
                            } label: {
                                if label == turn.speakerLabel {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                        Button("New Speaker", systemImage: "person.badge.plus") {
                            session.setSpeaker(index, "Speaker \(session.speakerLabels.count + 1)")
                        }
                    } label: {
                        Label(turn.speakerLabel, systemImage: "person.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Changes who spoke this turn")
                    HStack {
                        Text("\(time(turn.startTime)) – \(time(turn.endTime))")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        editMenu
                    }
                }
                TextField("Turn text", text: $text, axis: .vertical)
                    .lineLimit(1...14)
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: text) { _, new in if new != turn.text { session.setText(index, new) } }
            }
        }
        .padding(.vertical, 6)
        .onAppear { text = turn.text }
        .onChange(of: turn.text) { _, new in if new != text { text = new } }
    }

    /// Secondary edits in one menu, so each row stays a single touch target row.
    private var editMenu: some View {
        let parts = session.sentences(index)
        return Menu {
            Section {
                Button("Move First Word to Previous Turn", systemImage: "arrow.up.to.line") {
                    session.moveFirstWordToPrevious(index)
                }
                .disabled(index == 0)
                Button("Move Last Word to Next Turn", systemImage: "arrow.down.to.line") {
                    session.moveLastWordToNext(index)
                }
                .disabled(index + 1 >= session.turns.count)
            }
            Section {
                Menu("Split After Sentence", systemImage: "scissors") {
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
                }
                .disabled(parts.count < 2)
                Button("Merge with Previous Turn", systemImage: "arrow.merge") {
                    session.mergeWithPrevious(index)
                }
                .disabled(index == 0)
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .hoverEffect()
        .accessibilityLabel("More Actions for This Turn")
    }

    private func time(_ t: Double?) -> String {
        let s = Int(t ?? 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
