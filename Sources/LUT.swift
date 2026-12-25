import CoreImage
import Foundation
import UIKit

struct CubeLUT {
    let name: String
    let dimension: Int
    /// BGRA/RGBA float cube data (size = dimension^3 * 4 floats) for CIColorCubeWithColorSpace.
    let data: Data
    let isBuiltIn: Bool
}

final class LUTManager {
    static let shared = LUTManager()

    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private(set) var availableLUTs: [String] = []
    private var cache: [String: CubeLUT] = [:]

    static let offName = "OFF"
    static let clog3BuiltInName = "C-Log3→709"

    private init() {
        context = CIContext(options: [.useSoftwareRenderer: false])
        reloadList()
    }

    private var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("LUTs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func reloadList() {
        var names = [Self.offName, Self.clog3BuiltInName]
        if let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let files = urls
                .filter { $0.pathExtension.lowercased() == "cube" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            names.append(contentsOf: files)
        }
        availableLUTs = names
    }

    func isCustomLUT(_ name: String) -> Bool {
        return name != Self.offName && name != Self.clog3BuiltInName
    }

    func importCube(from sourceURL: URL) -> Result<String, Error> {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        do {
            let content = try String(contentsOf: sourceURL, encoding: .utf8)
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let safeName = baseName.isEmpty ? "ImportedLUT" : baseName
            let parsed = try Self.parseCube(content, name: safeName)
            let dest = directory.appendingPathComponent("\(safeName).cube")
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try content.write(to: dest, atomically: true, encoding: .utf8)
            cache[safeName] = parsed
            reloadList()
            return .success(safeName)
        } catch {
            return .failure(error)
        }
    }

    func deleteCustomLUT(named name: String) {
        guard isCustomLUT(name) else { return }
        let dest = directory.appendingPathComponent("\(name).cube")
        try? FileManager.default.removeItem(at: dest)
        cache.removeValue(forKey: name)
        reloadList()
    }

    func loadLUT(named name: String) -> CubeLUT? {
        if name == Self.offName { return nil }
        if let cached = cache[name] { return cached }
        if name == Self.clog3BuiltInName {
            let lut = Self.makeBuiltInCLog3To709()
            cache[name] = lut
            return lut
        }
        let url = directory.appendingPathComponent("\(name).cube")
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let parsed = try? Self.parseCube(text, name: name) else { return nil }
        cache[name] = parsed
        return parsed
    }

    /// Applies the selected 3D LUT with 0...1 intensity using Core Image's hardware-accelerated color cube.
    func apply(_ image: CGImage, lutName: String, intensity: Float) -> CGImage {
        let clamped = max(0, min(1, intensity))
        guard clamped > 0.001, let lut = loadLUT(named: lutName) else { return image }
        let baseCI = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        filter.setValue(lut.dimension, forKey: "inputCubeDimension")
        filter.setValue(lut.data, forKey: "inputCubeData")
        filter.setValue(colorSpace, forKey: "inputColorSpace")
        filter.setValue(baseCI, forKey: kCIInputImageKey)
        guard let cubeOut = filter.outputImage else { return image }

        let finalCI: CIImage
        if clamped < 0.999, let dissolve = CIFilter(name: "CIDissolveTransition") {
            dissolve.setValue(baseCI, forKey: kCIInputImageKey)
            dissolve.setValue(cubeOut, forKey: kCIInputTargetImageKey)
            dissolve.setValue(clamped, forKey: kCIInputTimeKey)
            finalCI = dissolve.outputImage ?? cubeOut
        } else {
            finalCI = cubeOut
        }
        return context.createCGImage(finalCI, from: baseCI.extent) ?? image
    }

    // MARK: Parser
    enum LUTError: LocalizedError {
        case missingSize
        case invalidSize(Int)
        case wrongEntryCount(expected: Int, got: Int)

        var errorDescription: String? {
            switch self {
            case .missingSize: return "Missing LUT_3D_SIZE in .cube file."
            case .invalidSize(let n): return "Unsupported LUT size \(n) (must be 2...64)."
            case .wrongEntryCount(let expected, let got):
                return "Incomplete LUT data (expected \(expected) RGB rows, got \(got))."
            }
        }
    }

    static func parseCube(_ text: String, name: String) throws -> CubeLUT {
        var size = 0
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var rgbValues: [Float] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("TITLE") { continue }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 2, let n = Int(parts[1]) { size = n }
                continue
            }
            if line.hasPrefix("DOMAIN_MIN") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMin = (r, g, b)
                }
                continue
            }
            if line.hasPrefix("DOMAIN_MAX") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMax = (r, g, b)
                }
                continue
            }
            if line.hasPrefix("LUT_1D_SIZE") || line.hasPrefix("LUT_1D_INPUT_RANGE") { continue }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 3,
               let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                let nr = max(0, min(1, (r - domainMin.0) / max(0.0001, domainMax.0 - domainMin.0)))
                let ng = max(0, min(1, (g - domainMin.1) / max(0.0001, domainMax.1 - domainMin.1)))
                let nb = max(0, min(1, (b - domainMin.2) / max(0.0001, domainMax.2 - domainMin.2)))
                rgbValues.append(nr)
                rgbValues.append(ng)
                rgbValues.append(nb)
                rgbValues.append(1.0)
            }
        }

        guard size > 0 else { throw LUTError.missingSize }
        guard size >= 2 && size <= 64 else { throw LUTError.invalidSize(size) }
        let expected = size * size * size
        let got = rgbValues.count / 4
        guard got == expected else { throw LUTError.wrongEntryCount(expected: expected, got: got) }

        let data = rgbValues.withUnsafeBufferPointer { Data(buffer: $0) }
        return CubeLUT(name: name, dimension: size, data: data, isBuiltIn: false)
    }

    // MARK: Built-in Canon C-Log3 -> Rec.709 preview approximation
    private static func makeBuiltInCLog3To709() -> CubeLUT {
        let size = 17
        var cube = [Float]()
        cube.reserveCapacity(size * size * size * 4)

        func clog3ToLinear(_ x: Float) -> Float {
            if x < 0.097465473 {
                return -(pow(10.0, (0.12783901 - x) / 0.36726845) - 1.0) / 14.98325
            } else if x <= 0.15277891 {
                return (x - 0.12512219) / 1.9754798
            } else {
                return (pow(10.0, (x - 0.12240537) / 0.36726845) - 1.0) / 14.98325
            }
        }

        func linearToRec709(_ lin: Float) -> Float {
            let v = max(0, min(1, lin))
            // Soft shoulder + Rec.709 OETF
            let rolled = v / (v + 0.18) * 1.18
            let c = max(0, min(1, rolled))
            if c < 0.018 { return 4.5 * c }
            return 1.099 * pow(c, 0.45) - 0.099
        }

        // In .cube / CIColorCube order: R varies fastest, then G, then B.
        for bi in 0..<size {
            for gi in 0..<size {
                for ri in 0..<size {
                    let rIn = Float(ri) / Float(size - 1)
                    let gIn = Float(gi) / Float(size - 1)
                    let bIn = Float(bi) / Float(size - 1)

                    var lr = clog3ToLinear(rIn)
                    var lg = clog3ToLinear(gIn)
                    var lb = clog3ToLinear(bIn)

                    // Subtle Cinema Gamut -> Rec.709 matrix approximation
                    let r709 = 1.48 * lr - 0.34 * lg - 0.14 * lb
                    let g709 = -0.11 * lr + 1.19 * lg - 0.08 * lb
                    let b709 = -0.02 * lr - 0.18 * lg + 1.20 * lb

                    lr = r709; lg = g709; lb = b709

                    cube.append(linearToRec709(lr))
                    cube.append(linearToRec709(lg))
                    cube.append(linearToRec709(lb))
                    cube.append(1.0)
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        return CubeLUT(name: Self.clog3BuiltInName, dimension: size, data: data, isBuiltIn: true)
    }
}
