import GladeStore
import SwiftUI

/// A floating Liquid Glass bar for playing a transcript's recording: back and
/// forward 10 seconds, play/pause, a scrubber, speed, and Scroll with Recording. The
/// transcript marks the sentence being spoken and scrolls along with it.
/// Shown only on the iPad that has the recording (the uploader's).
///
/// One glass capsule; the controls inside are plain glyphs (no glass of their
/// own). When the column is too narrow for everything, speed, Scroll with Recording,
/// and re-timing move into a More menu instead of being clipped.
struct PlaybackBar: View {
    @Environment(WorkspaceModel.self) private var model
    let transcript: Transcript
    @State private var scrubTime: Double?

    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(collapsed: false)
            bar(collapsed: true)
            // A phone (or the largest text sizes): the scrubber gets its own row.
            stacked
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var state: (playing: Bool, time: Double, duration: Double) {
        let player = model.app.player
        let following = model.isFollowing(transcript)
        let lastTurnEnd = transcript.turns.map(\.endTime).max() ?? 0
        return (
            following && player.isTranscriptPlaying,
            scrubTime ?? (following ? player.currentTime : 0),
            following && player.duration > 0 ? player.duration : lastTurnEnd
        )
    }

    private var stacked: some View {
        let s = state
        return VStack(spacing: 0) {
            scrubber(time: s.time, duration: s.duration)
                .padding(.horizontal, 10)
                .padding(.top, 8)
            HStack(spacing: 4) {
                transport(playing: s.playing, time: s.time)
                Spacer(minLength: 8)
                moreMenu(player: model.app.player)
            }
        }
        .labelStyle(.iconOnly)
        .tint(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording playback")
    }

    private func bar(collapsed: Bool) -> some View {
        let player = model.app.player
        let s = state
        return HStack(spacing: 4) {
            transport(playing: s.playing, time: s.time)
            scrubber(time: s.time, duration: s.duration)
                .frame(minWidth: collapsed ? 120 : 200)
                .padding(.horizontal, 8)

            if collapsed {
                moreMenu(player: player)
            } else {
                speedMenu(player: player)
                retimeControl
                followButton
            }
        }
        .labelStyle(.iconOnly)
        .tint(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording playback")
    }

    /// Back 10 seconds, play or pause, forward 10 seconds.
    @ViewBuilder private func transport(playing: Bool, time: Double) -> some View {
            Button {
                model.seek(transcript, to: time - 10)
            } label: {
                Label("Back 10 Seconds", systemImage: "gobackward.10")
            }
            .buttonStyle(PlaybackGlyphStyle())

            Button {
                model.togglePlayback(transcript)
            } label: {
                Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                    .imageScale(.large)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PlaybackGlyphStyle())
            .accessibilityHint(playing ? "" : "Plays the recording and follows along in the transcript")

            Button {
                model.seek(transcript, to: time + 10)
            } label: {
                Label("Forward 10 Seconds", systemImage: "goforward.10")
            }
            .buttonStyle(PlaybackGlyphStyle())
    }

    /// A thin track (no glass thumb), with the speaker and times underneath.
    private func scrubber(time: Double, duration: Double) -> some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { min(time, max(duration, 0.1)) },
                    set: {
                        // Move the position live, so the sentence marker
                        // follows the finger while scrubbing.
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
            .sliderThumbVisibility(.hidden)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(Self.clock(time)) of \(Self.clock(duration))")

            HStack(spacing: 6) {
                Text(Self.clock(time))
                Spacer(minLength: 4)
                Text(currentTurn(at: time)?.speakerLabel ?? "")
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("-" + Self.clock(max(0, duration - time)))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private func speedMenu(player: TurnPlayer) -> some View {
        Menu {
            speedPicker(player: player)
        } label: {
            Text(Self.rateLabel(player.rate))
                .font(.subheadline.monospacedDigit().weight(.medium))
        }
        .menuStyle(.button)
        .buttonStyle(PlaybackGlyphStyle())
        .accessibilityLabel("Playback speed")
        .accessibilityValue(Self.rateLabel(player.rate))
    }

    private func speedPicker(player: TurnPlayer) -> some View {
        Picker("Speed", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
            ForEach(Self.rates, id: \.self) { Text(Self.rateLabel($0)).tag($0) }
        }
    }

    @ViewBuilder private var retimeControl: some View {
        if model.app.retiming.contains(transcript.objectID) {
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityLabel("Improving sentence timing")
        } else if model.app.recordingWords(for: transcript) == nil {
            Button {
                model.retime(transcript)
            } label: {
                Label("Improve Sentence Timing", systemImage: "waveform.badge.magnifyingglass")
            }
            .buttonStyle(PlaybackGlyphStyle())
            .accessibilityHint("Sentence timing is estimated. Transcribes the recording again on \(DeviceNoun.this) to find when each word was said.")
        }
    }

    /// An on/off glyph: tinted when on, like the system's toggling bar
    /// buttons, rather than a toggle button with a glass background of its own.
    private var followButton: some View {
        let on = model.followsPlayback
        return Button {
            model.followsPlayback.toggle()
        } label: {
            Label("Scroll with Recording", systemImage: "text.line.first.and.arrowtriangle.forward")
                // The project's accent (the bar tints its glyphs .primary).
                .foregroundStyle(on ? model.project.accent.color : Color.secondary)
        }
        .buttonStyle(PlaybackGlyphStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(on ? "Stops scrolling with the recording" : "Scrolls the transcript with the recording")
    }

    private func moreMenu(player: TurnPlayer) -> some View {
        @Bindable var model = model
        return Menu {
            Toggle(isOn: $model.followsPlayback) {
                Label("Scroll with Recording", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Menu {
                speedPicker(player: player)
            } label: {
                Label("Speed", systemImage: "gauge.with.dots.needle.67percent")
                Text(Self.rateLabel(player.rate))
            }
            if model.app.recordingWords(for: transcript) == nil {
                Button {
                    model.retime(transcript)
                } label: {
                    Label("Improve Sentence Timing", systemImage: "waveform.badge.magnifyingglass")
                }
                .disabled(model.app.retiming.contains(transcript.objectID))
            }
        } label: {
            Label("More Playback Options", systemImage: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(PlaybackGlyphStyle())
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

/// A bare glyph with a 44 pt touch target and the standard press and pointer
/// highlight; no background, so nothing draws glass inside the bar's glass.
private struct PlaybackGlyphStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 40, minHeight: 44)
            .touchTarget(vertical: 0, horizontal: 2)
            .opacity(configuration.isPressed ? 0.45 : 1)
            .hoverEffect(.highlight)
    }
}
