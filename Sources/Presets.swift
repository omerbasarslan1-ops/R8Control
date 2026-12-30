import CoreGraphics
import Foundation

enum PresetCategory: String, CaseIterable, Codable {
    case video, photo, anamorphic

    var title: String {
        switch self {
        case .video: return "VIDEO"
        case .photo: return "PHOTO"
        case .anamorphic: return "ANAMORPHIC"
        }
    }
}

struct CameraPreset: Codable, Equatable {
    let id: String
    var name: String
    var category: PresetCategory
    var isBuiltIn: Bool

    // Camera exposure/video settings (optional so missing options are safely skipped)
    var cameraSettings: [String: String]

    // Monitoring / framing assists
    var squeeze: Double
    var guideRatio: Double
    var grid: Int
    var crosshair: Bool
    var zebra: Int
    var peaking: Bool
    var falseColor: Bool
    var mono: Bool
    var histogram: Bool
    var waveform: Bool
    var lutName: String
    var lutIntensity: Float
}

final class PresetStore {
    static let shared = PresetStore()
    private let key = "r8control.saved_presets.v1"

    private(set) var customPresets: [CameraPreset] = []

    let builtInPresets: [CameraPreset] = [
        CameraPreset(
            id: "builtin-video-24",
            name: "24p Cinema",
            category: .video,
            isBuiltIn: true,
            cameraSettings: ["framerate": "4K 24p", "shutter": "1/50", "iso": "800"],
            squeeze: 1.0, guideRatio: 16.0 / 9.0, grid: 1, crosshair: false,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: true,
            lutName: LUTManager.clog3BuiltInName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-video-60",
            name: "60p Slow-Mo",
            category: .video,
            isBuiltIn: true,
            cameraSettings: ["framerate": "4K 60p", "shutter": "1/125"],
            squeeze: 1.0, guideRatio: 16.0 / 9.0, grid: 1, crosshair: false,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: false,
            lutName: LUTManager.offName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-photo-clean",
            name: "Stills Clean",
            category: .photo,
            isBuiltIn: true,
            cameraSettings: ["shutter": "1/200", "aperture": "f/4", "iso": "400"],
            squeeze: 1.0, guideRatio: 0.0, grid: 1, crosshair: false,
            zebra: 0, peaking: false, falseColor: false, mono: false,
            histogram: true, waveform: false,
            lutName: LUTManager.offName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-ana-16",
            name: "1.6x Scope",
            category: .anamorphic,
            isBuiltIn: true,
            cameraSettings: ["framerate": "4K 24p", "shutter": "1/50"],
            squeeze: 1.6, guideRatio: 2.39, grid: 1, crosshair: true,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: true,
            lutName: LUTManager.clog3BuiltInName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-ana-20",
            name: "2x Scope",
            category: .anamorphic,
            isBuiltIn: true,
            cameraSettings: ["framerate": "4K 24p", "shutter": "1/50"],
            squeeze: 2.0, guideRatio: 2.39, grid: 1, crosshair: true,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: false,
            lutName: LUTManager.clog3BuiltInName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-video-4k30-is",
            name: "4K 30p Handheld",
            category: .video,
            isBuiltIn: true,
            cameraSettings: ["framerate": "4K 30p", "shutter": "1/60", "stabilization": "ON"],
            squeeze: 1.0, guideRatio: 16.0 / 9.0, grid: 1, crosshair: false,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: false,
            lutName: LUTManager.offName, lutIntensity: 1.0
        ),
        CameraPreset(
            id: "builtin-video-120p",
            name: "FHD 120p Slo-Mo",
            category: .video,
            isBuiltIn: true,
            cameraSettings: ["framerate": "FHD 120p", "shutter": "1/250", "stabilization": "OFF"],
            squeeze: 1.0, guideRatio: 16.0 / 9.0, grid: 1, crosshair: false,
            zebra: 95, peaking: true, falseColor: false, mono: false,
            histogram: false, waveform: false,
            lutName: LUTManager.offName, lutIntensity: 1.0
        )
    ]

    private init() {
        load()
    }

    var allPresets: [CameraPreset] {
        return builtInPresets + customPresets
    }

    func presets(in category: PresetCategory?) -> [CameraPreset] {
        guard let cat = category else { return allPresets }
        return allPresets.filter { $0.category == cat }
    }

    func save(_ preset: CameraPreset) {
        if let idx = customPresets.firstIndex(where: { $0.id == preset.id }) {
            customPresets[idx] = preset
        } else {
            customPresets.insert(preset, at: 0)
        }
        persist()
    }

    func delete(id: String) {
        customPresets.removeAll { $0.id == id }
        persist()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([CameraPreset].self, from: data) else { return }
        customPresets = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(customPresets) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
