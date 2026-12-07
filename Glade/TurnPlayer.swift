import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// Plays a local recording, either one stretch (a speaker turn) or the whole
/// transcript with a running position the transcript view follows. Only the
/// uploader has the audio; it never leaves this Mac.
@MainActor
@Observable
final class TurnPlayer {
    /// What a one-turn playback is playing (for example a turn ID), so the UI
    /// can show a stop button.
    private(set) var playingKey: String?
    /// The transcript loaded for follow-along playback, if any.
    private(set) var transcriptKey: String?
    /// Follow-along state, updated about ten times a second while playing.
    private(set) var isTranscriptPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    var rate: Float = 1 {
        didSet {
            if isTranscriptPlaying { player?.rate = rate }
            publishNowPlaying()
        }
    }
    /// Shown in Control Center's Now Playing while following a transcript.
    var nowPlayingTitle: String?

    private var player: AVAudioPlayer?
    private var url: URL?
    private var stopTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

    var isPlaying: Bool { playingKey != nil || isTranscriptPlaying }

    init() { installRemoteCommands() }

    // MARK: One turn

    /// Plays `url` from `start` to `end` seconds.
    func play(_ url: URL, from start: Double, to end: Double, key: String) {
        stop()
        guard let player = load(url) else { return }
        player.rate = 1
        player.currentTime = max(0, start)
        player.play()
        playingKey = key
        let duration = max(0.2, end - start)
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func toggle(_ url: URL, from start: Double, to end: Double, key: String) {
        if playingKey == key { stop() } else { play(url, from: start, to: end, key: key) }
    }

    // MARK: Follow-along

    /// Plays the transcript's recording from `time` (or from where it was
    /// paused) and keeps `currentTime` up to date.
    func playTranscript(_ url: URL, key: String, from time: Double? = nil) {
        stop()
        guard let player = load(url) else { return }
        if transcriptKey != key {
            transcriptKey = key
            currentTime = 0
        }
        duration = player.duration
        var start = time ?? currentTime
        if start >= duration - 0.1 { start = 0 }
        player.currentTime = max(0, start)
        player.rate = rate
        player.play()
        currentTime = player.currentTime
        isTranscriptPlaying = true
        publishNowPlaying()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.tick()
            }
        }
    }

    func pauseTranscript() {
        ticker?.cancel()
        ticker = nil
        if isTranscriptPlaying {
            currentTime = player?.currentTime ?? currentTime
            player?.pause()
            isTranscriptPlaying = false
            publishNowPlaying()
        }
        isTranscriptPlaying = false
    }

    func toggleTranscript(_ url: URL, key: String) {
        if isTranscriptPlaying, transcriptKey == key { pauseTranscript() } else { playTranscript(url, key: key) }
    }

    /// Moves the follow-along position, playing or not.
    func seek(_ url: URL, key: String, to time: Double) {
        if isTranscriptPlaying, transcriptKey == key {
            let t = max(0, min(time, duration))
            player?.currentTime = t
            currentTime = t
            publishNowPlaying()
        } else {
            stop()
            if let player = load(url) { duration = player.duration }
            transcriptKey = key
            currentTime = max(0, min(time, duration))
        }
    }

    /// Stops any playback, keeping the follow-along position.
    func stop() {
        stopTask?.cancel()
        stopTask = nil
        pauseTranscript()
        player?.pause()
        playingKey = nil
    }

    // MARK: System media controls

    /// The keyboard's Play/Pause key, headphone controls, and Control Center
    /// act on the transcript recording that was last played.
    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (TurnPlayer, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                guard let self else { return .commandFailed }
                Task { @MainActor in action(self, event) }
                return .success
            }
        }
        on(center.togglePlayPauseCommand) { p, _ in p.resumeOrPause() }
        on(center.playCommand) { p, _ in if !p.isTranscriptPlaying { p.resumeOrPause() } }
        on(center.pauseCommand) { p, _ in p.pauseTranscript() }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.preferredIntervals = [10]
        on(center.skipBackwardCommand) { p, _ in p.skip(by: -10) }
        on(center.skipForwardCommand) { p, _ in p.skip(by: 10) }
        on(center.changePlaybackPositionCommand) { p, event in
            if let e = event as? MPChangePlaybackPositionCommandEvent { p.skip(by: e.positionTime - p.currentTime) }
        }
    }

    private func resumeOrPause() {
        guard let url, let key = transcriptKey else { return }
        toggleTranscript(url, key: key)
    }

    private func skip(by delta: Double) {
        guard let url, let key = transcriptKey else { return }
        seek(url, key: key, to: currentTime + delta)
    }

    private func publishNowPlaying() {
        let info = MPNowPlayingInfoCenter.default()
        guard transcriptKey != nil else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return
        }
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowPlayingTitle ?? "Interview Recording",
            MPMediaItemPropertyArtist: "Glade",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isTranscriptPlaying ? Double(rate) : 0,
        ]
        info.playbackState = isTranscriptPlaying ? .playing : .paused
    }

    private func tick() {
        guard let player, isTranscriptPlaying else { return }
        currentTime = player.currentTime
        if !player.isPlaying {
            // Reached the end of the recording.
            currentTime = duration
            pauseTranscript()
        }
    }

    private func load(_ url: URL) -> AVAudioPlayer? {
        if self.url != url || player == nil {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.enableRate = true
            #if DEBUG
                // Demo runs drive playback for screenshots; keep them silent.
                if DebugSnapshot.isEnabled { player?.volume = 0 }
            #endif
            player?.prepareToPlay()
            self.url = player == nil ? nil : url
        }
        return player
    }
}
