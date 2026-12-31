import AVFoundation
import Foundation

/// Original two-tone recording acknowledgement; no copied camera sound sample is used.
final class RecordingCue {
    static let shared = RecordingCue()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var connected = false

    private init() {}

    func play(started: Bool) {
        let enabled = UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true
        guard enabled,
              let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        if !connected {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            connected = true
        }

        let tones: [(Double, Double)] = started
            ? [(660.0, 0.075), (990.0, 0.11)]
            : [(990.0, 0.075), (660.0, 0.11)]
        let gapFrames = Int(44_100.0 * 0.035)
        let toneFrames = tones.map { Int(44_100.0 * $0.1) }
        let totalFrames = toneFrames.reduce(0, +) + gapFrames * (tones.count - 1)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames)),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(totalFrames)

        var cursor = 0
        for (index, tone) in tones.enumerated() {
            let frameCount = toneFrames[index]
            for frame in 0..<frameCount {
                let progress = Double(frame) / Double(max(1, frameCount))
                let envelope = min(1.0, min(progress * 14.0, (1.0 - progress) * 14.0))
                let phase = 2.0 * Double.pi * tone.0 * Double(frame) / 44_100.0
                samples[cursor + frame] = Float(sin(phase) * 0.13 * envelope)
            }
            cursor += frameCount + (index == tones.count - 1 ? 0 : gapFrames)
        }

        do {
            if !engine.isRunning { try engine.start() }
            player.stop()
            player.scheduleBuffer(buffer, completionHandler: nil)
            player.play()
        } catch {
            DebugLog.shared.add("Recording cue unavailable: \(error.localizedDescription)")
        }
    }
}
