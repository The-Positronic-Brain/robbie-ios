import AVFoundation
import Observation
import RobbieKit

/**
 Playing a recording back while reading its transcript (Android `NotePlayer`). The file is
 downloaded and played from disk: seeking is the whole interaction.
 */
@MainActor
@Observable
final class NotePlayer: NSObject, AVAudioPlayerDelegate {

    private(set) var evidenceId: String?
    private(set) var playing = false
    private(set) var positionMs: Int = 0
    private(set) var durationMs: Int = 0
    private(set) var loading = false
    private(set) var problem: String?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Moves on every release, so a load that finishes late does not bring a player back.
    @ObservationIgnored private var generation = 0

    func load(_ id: String, model: RobbieModel) async {
        if evidenceId == id && player != nil { return }
        release()
        evidenceId = id
        loading = true
        let mine = generation
        var file = PlaybackFiles.find(id)
        if file == nil {
            guard let data = await model.recordingContent(id) else {
                fail(mine, "The recording is on the server. It needs a connection to play.")
                return
            }
            guard mine == generation else { return }
            let audio = await Task.detached { playableAudio(data) }.value
            // Released while converting, as a deleted note's is: nothing is written to disk.
            guard mine == generation else { return }
            guard let audio else {
                fail(mine, "This recording's format cannot be played on this phone.")
                return
            }
            file = try? PlaybackFiles.store(audio, for: id)
        }
        guard mine == generation else { return }
        guard let file, let next = try? AVAudioPlayer(contentsOf: file) else {
            fail(mine, "That recording could not be played.")
            return
        }
        next.delegate = self
        next.prepareToPlay()
        player = next
        durationMs = Int(next.duration * 1000)
        loading = false
    }

    private func fail(_ mine: Int, _ words: String) {
        guard mine == generation else { return }
        loading = false
        problem = words
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying { pause() } else { play() }
    }

    /// Jump to a moment, and play from there: what tapping a line means.
    func seek(to ms: Int, andPlay: Bool = true) {
        guard let player else { return }
        let target = min(max(ms, 0), durationMs)
        player.currentTime = Double(target) / 1000
        positionMs = target
        if andPlay && !player.isPlaying { play() }
    }

    func pause() {
        player?.pause()
        playing = false
        ticker?.cancel()
    }

    private func play() {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        playing = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                guard let self, let player = self.player, player.isPlaying else { return }
                self.positionMs = Int(player.currentTime * 1000)
            }
        }
    }

    func release() {
        generation += 1
        ticker?.cancel()
        let wasPlaying = player?.isPlaying ?? false
        player?.stop()
        player = nil
        if wasPlaying {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        evidenceId = nil
        playing = false
        positionMs = 0
        durationMs = 0
        loading = false
        problem = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.ticker?.cancel()
            self.playing = false
            self.positionMs = 0
        }
    }
}
