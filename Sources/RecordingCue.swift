import AVFoundation
import Foundation

/// Synthesized FX3-inspired recording acknowledgement. No camera audio sample is copied.
final class RecordingCue {
    static let shared = RecordingCue()

    private struct Tone {
        let frequency: Double
        let duration: Double
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let sampleRate = 44_100.0
    private var connected = false

    private init() {
        player.volume = 0.9
    }

    func play(started: Bool) {
        let enabled = UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true
        guard enabled else { return }

        // Keep AVAudioEngine operations on the main queue, alongside the camera state UI.
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.play(started: started) }
            return
        }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        if !connected {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            connected = true
        }

        // Recording starts with a crisp rising pair; stopping plays the same signature in reverse.
        let tones: [Tone] = started
            ? [Tone(frequency: 880.0, duration: 0.070), Tone(frequency: 1_320.0, duration: 0.105)]
            : [Tone(frequency: 1_320.0, duration: 0.070), Tone(frequency: 880.0, duration: 0.125)]
        let gapFrames = Int(sampleRate * 0.040)
        let toneFrames = tones.map { Int(sampleRate * $0.duration) }
        let totalFrames = toneFrames.reduce(0, +) + gapFrames * (tones.count - 1)

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(totalFrames)
        ), let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(totalFrames)

        var cursor = 0
        for (index, tone) in tones.enumerated() {
            let frameCount = toneFrames[index]
            let attackFrames = max(1, Int(sampleRate * 0.004))
            let releaseFrames = max(1, Int(sampleRate * 0.018))
            for frame in 0..<frameCount {
                let attack = min(1.0, Double(frame) / Double(attackFrames))
                let release = min(1.0, Double(frameCount - 1 - frame) / Double(releaseFrames))
                let envelope = min(attack, release)
                let phase = 2.0 * Double.pi * tone.frequency * Double(frame) / sampleRate
                let fundamental = sin(phase)
                let harmonic = sin(phase * 2.0) * 0.14
                samples[cursor + frame] = Float((fundamental + harmonic) * 0.20 * envelope)
            }
            cursor += frameCount + (index == tones.count - 1 ? 0 : gapFrames)
        }

        do {
            // Activate the current session without changing the app's microphone/Audio VU category.
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            player.stop()
            player.scheduleBuffer(buffer, completionHandler: nil)
            player.play()
        } catch {
            DebugLog.shared.add("Recording cue unavailable: \(error.localizedDescription)")
        }
    }
}
