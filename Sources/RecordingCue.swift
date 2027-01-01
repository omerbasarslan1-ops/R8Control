import AVFoundation
import Foundation

public enum RecordingCueProfile: String, CaseIterable, Equatable {
    case fx3
    case shortBeep
    case silent
}

/// Plays the bundled noise-canceled start and stop recording sound effects
/// (or a synthesized short beep) while keeping the app's Audio VU microphone session intact.
public final class RecordingCue {
    public static let shared = RecordingCue()
    public static let profileDefaultsKey = "r8control.recordingCue.profile"
    public static let forceSpeakerDefaultsKey = "r8control.recordingCue.forceSpeaker"

    public var profile: RecordingCueProfile {
        get {
            if let raw = UserDefaults.standard.string(forKey: RecordingCue.profileDefaultsKey),
               let stored = RecordingCueProfile(rawValue: raw) {
                return stored
            }
            return _profile
        }
        set {
            _profile = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: RecordingCue.profileDefaultsKey)
        }
    }

    /// `true`: hoparlör yönlendirmesini korumaya çalışır; `false`: kulaklık/Bluetooth varsayılan çıkışını kullanır.
    public var forceSpeakerWhenExternalConnected: Bool {
        get {
            if UserDefaults.standard.object(forKey: RecordingCue.forceSpeakerDefaultsKey) != nil {
                return UserDefaults.standard.bool(forKey: RecordingCue.forceSpeakerDefaultsKey)
            }
            return _forceSpeakerWhenExternalConnected
        }
        set {
            _forceSpeakerWhenExternalConnected = newValue
            UserDefaults.standard.set(newValue, forKey: RecordingCue.forceSpeakerDefaultsKey)
        }
    }

    private var _profile: RecordingCueProfile
    private var _forceSpeakerWhenExternalConnected: Bool
    private var startPlayer: AVAudioPlayer?
    private var stopPlayer: AVAudioPlayer?
    private var startBeepPlayer: AVAudioPlayer?
    private var stopBeepPlayer: AVAudioPlayer?

    public init(
        profile: RecordingCueProfile = .fx3,
        forceSpeakerWhenExternalConnected: Bool = true
    ) {
        self._profile = profile
        self._forceSpeakerWhenExternalConnected = forceSpeakerWhenExternalConnected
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

    private func loadBeepPlayer(started: Bool) -> AVAudioPlayer? {
        let freq = started ? 1200.0 : 800.0
        guard let wavData = RecordingCue.makeBeepWAV(frequencyHz: freq, durationMs: 70) else {
            return nil
        }
        do {
            let player = try AVAudioPlayer(data: wavData)
            player.volume = 1.0
            player.prepareToPlay()
            return player
        } catch {
            DebugLog.shared.add("Recording cue beep failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        let forceSpeaker = forceSpeakerWhenExternalConnected

        if session.category == .playAndRecord {
            // Audio VU meter is active: keep recording + mic session.
            try session.setActive(true)
            if forceSpeaker {
                try session.overrideOutputAudioPort(.speaker)
            } else if RecordingCue.hasExternalOutputRoute(session: session) {
                try session.overrideOutputAudioPort(.none)
            }
        } else {
            // Use .playback so start/stop cues are audible even if Silent switch is ON.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if forceSpeaker {
                try? session.overrideOutputAudioPort(.speaker)
            } else if RecordingCue.hasExternalOutputRoute(session: session) {
                try? session.overrideOutputAudioPort(.none)
            }
        }
    }

    public func playStart() {
        play(started: true)
    }

    public func playStop() {
        play(started: false)
    }

    public func play(started: Bool) {
        let enabled = UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true
        guard enabled else { return }

        let activeProfile = profile
        guard activeProfile != .silent else { return }

        // Keep AVAudioPlayer operations on the main queue, alongside the camera state UI.
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.play(started: started) }
            return
        }

        let name = started ? "sony_rec_start_clean" : "sony_rec_stop_clean"
        let player: AVAudioPlayer?
        switch activeProfile {
        case .fx3:
            if started, startPlayer == nil { startPlayer = loadPlayer(named: name) }
            if !started, stopPlayer == nil { stopPlayer = loadPlayer(named: name) }
            player = started ? startPlayer : stopPlayer
        case .shortBeep:
            if started, startBeepPlayer == nil { startBeepPlayer = loadBeepPlayer(started: true) }
            if !started, stopBeepPlayer == nil { stopBeepPlayer = loadBeepPlayer(started: false) }
            player = started ? startBeepPlayer : stopBeepPlayer
        case .silent:
            player = nil
        }

        guard let activePlayer = player else { return }

        do {
            try configureAudioSession()
            startPlayer?.stop()
            stopPlayer?.stop()
            startBeepPlayer?.stop()
            stopBeepPlayer?.stop()
            activePlayer.volume = 1.0
            activePlayer.currentTime = 0
            activePlayer.prepareToPlay()
            let ok = activePlayer.play()
            if !ok {
                DebugLog.shared.add("Recording cue play() returned false for \(activeProfile.rawValue)")
            }
        } catch {
            DebugLog.shared.add("Recording cue unavailable: \(error.localizedDescription)")
        }
    }

    private static func hasExternalOutputRoute(session: AVAudioSession) -> Bool {
        let externalPorts: Set<AVAudioSession.Port> = [
            .headphones,
            .bluetoothA2DP,
            .bluetoothHFP,
            .bluetoothLE,
            .airPlay,
            .usbAudio
        ]
        return session.currentRoute.outputs.contains { externalPorts.contains($0.portType) }
    }

    private static func makeBeepWAV(frequencyHz: Double, durationMs: Int) -> Data? {
        let sampleRate = 44_100
        let sampleCount = max(1, (sampleRate * durationMs) / 1000)
        let dataSize = sampleCount * 2
        let riffSize = 36 + dataSize

        var data = Data(capacity: 44 + dataSize)
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        data.appendLittleEndian(UInt32(riffSize))
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1)) // PCM
        data.appendLittleEndian(UInt16(1)) // mono
        data.appendLittleEndian(UInt32(sampleRate))
        data.appendLittleEndian(UInt32(sampleRate * 2))
        data.appendLittleEndian(UInt16(2))
        data.appendLittleEndian(UInt16(16))
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        data.appendLittleEndian(UInt32(dataSize))

        let fadeSamples = min(sampleCount / 6, 120)
        for i in 0..<sampleCount {
            let phase = (2.0 * Double.pi * frequencyHz * Double(i)) / Double(sampleRate)
            var envelope = 1.0
            if i < fadeSamples {
                envelope = Double(i) / Double(max(1, fadeSamples))
            } else if i >= (sampleCount - fadeSamples) {
                envelope = Double(sampleCount - i) / Double(max(1, fadeSamples))
            }
            let sample = Int16((sin(phase) * 0.35 * envelope * Double(Int16.max)).rounded())
            data.appendLittleEndian(sample)
        }
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { rawBuffer in
            append(contentsOf: rawBuffer)
        }
    }
}
