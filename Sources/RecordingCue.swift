import AVFoundation
import Foundation

/// Plays the bundled noise-canceled start and stop recording sound effects
/// through the iPhone speakers, including when the Silent switch is on,
/// without breaking the app's Audio VU microphone session.
final class RecordingCue {
    static let shared = RecordingCue()

    private var startPlayer: AVAudioPlayer?
    private var stopPlayer: AVAudioPlayer?

    private init() {
        startPlayer = loadPlayer(named: "sony_rec_start_clean")
        stopPlayer = loadPlayer(named: "sony_rec_stop_clean")
    }

    private func loadPlayer(named name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mp3") else {
            DebugLog.shared.add("Recording cue missing: \(name).mp3")
            return nil
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 1.0
            player.prepareToPlay()
            return player
        } catch {
            DebugLog.shared.add("Recording cue load failed (\(name).mp3): \(error.localizedDescription)")
            return nil
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord {
            // Audio VU meter is active: keep recording + mic session, force speaker output.
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } else {
            // Use .playback so start/stop cues are audible out of the speakers even if Silent switch is ON.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        }
    }

    func play(started: Bool) {
        let enabled = UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true
        guard enabled else { return }

        // Keep AVAudioPlayer operations on the main queue, alongside the camera state UI.
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.play(started: started) }
            return
        }

        let name = started ? "sony_rec_start_clean" : "sony_rec_stop_clean"
        if started, startPlayer == nil { startPlayer = loadPlayer(named: name) }
        if !started, stopPlayer == nil { stopPlayer = loadPlayer(named: name) }
        guard let player = started ? startPlayer : stopPlayer else { return }

        do {
            try configureAudioSession()
            let otherPlayer = started ? stopPlayer : startPlayer
            otherPlayer?.stop()
            player.volume = 1.0
            player.currentTime = 0
            player.prepareToPlay()
            let ok = player.play()
            if !ok {
                DebugLog.shared.add("Recording cue play() returned false for \(name).mp3")
            }
        } catch {
            DebugLog.shared.add("Recording cue unavailable: \(error.localizedDescription)")
        }
    }
}
