import GladeStore
import SwiftUI

/// A floating Liquid Glass bar for playing a transcript's recording. The
/// transcript marks the sentence being spoken and scrolls along with it.
/// Shown only on the Mac that has the recording (the uploader's).
struct PlaybackBar: View {
    @Environment(WorkspaceModel.self) private var model
    let transcript: Transcript
    @State private var scrubTime: Double?

    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        @Bindable var model = model
        let player = model.app.player
        let following = model.isFollowing(transcript)
        let playing = following && player.isTranscriptPlaying
        let lastTurnEnd = transcript.turns.map(\.endTime).max() ?? 0
        let duration = following && player.duration > 0 ? player.duration : lastTurnEnd
        let time = scrubTime ?? (following ? player.currentTime : 0)
        let speaker = currentTurn(at: time)?.speakerLabel

        return HStack(spacing: 10) {
            Button {
                model.seek(transcript, to: time - 10)
            } label: {
                Label("Back 10 Seconds", systemImage: "gobackward.10")
            }
            .help("Back 10 seconds (⌥⌘←)")

            Button {
                model.togglePlayback(transcript)
            } label: {
                Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
            }
            .help(playing ? "Pause (Space or ⌥⌘P)" : "Play the recording and follow along (Space or ⌥⌘P)")

            Button {
                model.seek(transcript, to: time + 10)
            } label: {
                Label("Forward 10 Seconds", systemImage: "goforward.10")
            }
            .help("Forward 10 seconds (⌥⌘→)")

            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(speaker ?? "Recording")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text("\(Self.clock(time)) / \(Self.clock(duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { min(time, max(duration, 0.1)) },
                        set: {
                            // Move the position live, so the sentence marker
                            // follows the thumb while scrubbing.
                            scrubTime = $0
                            model.seek(transcript, to: $0)
                        }),
                    in: 0...max(duration, 0.1)
                ) { editing in
                    model.isScrubbing = editing
                    if !editing, let t = scrubTime {
                        model.seek(transcript, to: t)
                        scrubTime = nil
                    }
                }
                .controlSize(.small)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(Self.clock(time)) of \(Self.clock(duration))")
            }
            .frame(minWidth: 180)

            Menu {
                Picker("Speed", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    ForEach(Self.rates, id: \.self) { Text(Self.rateLabel($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Self.rateLabel(player.rate)).monospacedDigit()
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Playback speed")
            .accessibilityLabel("Playback speed, \(Self.rateLabel(player.rate))")

            if model.app.retiming.contains(transcript.objectID) {
                ProgressView()
                    .controlSize(.small)
                    .help("Finding when each word was said…")
                    .accessibilityLabel("Improving sentence timing")
            } else if model.app.recordingWords(for: transcript) == nil {
                Button {
                    model.retime(transcript)
                } label: {
                    Label("Improve Sentence Timing", systemImage: "waveform.badge.magnifyingglass")
                }
                .help("Sentence timing is estimated for this interview. Transcribe the recording again on this Mac to find when each word was said.")
            }

            Toggle(isOn: $model.followsPlayback) {
                Label("Scroll with Recording", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .toggleStyle(.button)
            .help(model.followsPlayback ? "Stop scrolling with the recording" : "Scroll the transcript with the recording")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 640)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording playback")
    }

    private func currentTurn(at time: Double) -> SpeakerTurn? {
        transcript.orderedTurns.last { $0.endTime > 0 && $0.startTime <= time }
    }

    static func clock(_ t: Double) -> String {
        let s = max(0, Int(t.rounded(.down)))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func rateLabel(_ r: Float) -> String {
        r == r.rounded() ? "\(Int(r))×" : "\(r.formatted(.number.precision(.fractionLength(0...2))))×"
    }
}
