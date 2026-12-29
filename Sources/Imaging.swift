import UIKit

enum PeakingColor: Int, CaseIterable {
    case red, green, yellow, cyan

    var title: String {
        switch self {
        case .red: return "RED"
        case .green: return "GRN"
        case .yellow: return "YEL"
        case .cyan: return "CYN"
        }
    }

    var rgb: (UInt8, UInt8, UInt8) {
        switch self {
        case .red: return (255, 45, 45)
        case .green: return (45, 255, 95)
        case .yellow: return (255, 230, 40)
        case .cyan: return (40, 235, 255)
        }
    }
}

enum WaveformMode: Int, CaseIterable {
    case off, luma, rgbParade

    var title: String {
        switch self {
        case .off: return "OFF"
        case .luma: return "LUMA"
        case .rgbParade: return "RGB"
        }
    }
}

struct Assists {
    var zebra = 0          // threshold in percent, 0 = off
    var peaking = false
    var peakingColor: PeakingColor = .red
    var falseColor = false
    var mono = false
    var histogram = false
    var waveform = false
    var waveformMode: WaveformMode = .off
    var vectorscope = false
    var lutName: String = LUTManager.offName
    var lutIntensity: Float = 1.0

    var hasLUT: Bool { return lutName != LUTManager.offName && lutIntensity > 0.001 }
    var activeWaveform: WaveformMode {
        if waveformMode != .off { return waveformMode }
        return waveform ? .luma : .off
    }
    var needsPixels: Bool {
        return zebra > 0 || peaking || falseColor || mono || histogram || activeWaveform != .off || vectorscope
    }
}

struct Processed {
    let image: CGImage
    let histogram: [Int]?
    let waveform: CGImage?
    let vectorscope: CGImage?
}

enum Imaging {
    static func process(_ source: CGImage, _ a: Assists, maxWidth: Int) -> Processed {
        // Compute scopes/peaking/zebra from the camera signal, then apply the preview LUT cleanly.
        let lumaBase = source
        if !a.needsPixels {
            let finalImage = a.hasLUT
                ? LUTManager.shared.apply(lumaBase, lutName: a.lutName, intensity: a.lutIntensity)
                : lumaBase
            return Processed(image: finalImage, histogram: nil, waveform: nil, vectorscope: nil)
        }

        let displaySource = a.hasLUT
            ? LUTManager.shared.apply(source, lutName: a.lutName, intensity: a.lutIntensity)
            : source

        let w = min(displaySource.width, maxWidth)
        let h = displaySource.height * w / displaySource.width
        guard w > 2, h > 2,
              let ctx = context(w, h), let base = ctx.data,
              let scopeCtx = context(w, h), let scopeBase = scopeCtx.data else {
            return Processed(image: displaySource, histogram: nil, waveform: nil, vectorscope: nil)
        }

        ctx.draw(displaySource, in: CGRect(x: 0, y: 0, width: w, height: h))
        scopeCtx.draw(lumaBase, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = base.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let sp = scopeBase.bindMemory(to: UInt8.self, capacity: w * h * 4)

        var luma = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let o = i * 4
            luma[i] = UInt8((Int(sp[o]) * 54 + Int(sp[o + 1]) * 183 + Int(sp[o + 2]) * 19) >> 8)
        }

        var hist: [Int]? = nil
        if a.histogram {
            var bins = [Int](repeating: 0, count: 64)
            for v in luma { bins[Int(v) >> 2] += 1 }
            hist = bins
        }

        let wave: CGImage?
        switch a.activeWaveform {
        case .off: wave = nil
        case .luma: wave = waveformLuma(luma, w, h)
        case .rgbParade: wave = waveformRGBParade(sp, w, h)
        }

        let vec = a.vectorscope ? vectorscopeImage(sp, w, h) : nil

        let threshold = a.zebra * 255 / 100
        let peakRGB = a.peakingColor.rgb
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let o = i * 4
                let v = Int(luma[i])
                if a.falseColor {
                    paint(p, o, falseColor(v))
                } else if a.mono {
                    let dv = UInt8((Int(p[o]) * 54 + Int(p[o + 1]) * 183 + Int(p[o + 2]) * 19) >> 8)
                    paint(p, o, (dv, dv, dv))
                }
                if a.zebra > 0 && v >= threshold && ((x + y) / 4) % 2 == 0 { paint(p, o, (0, 0, 0)) }
                if a.peaking && x > 0 && x < w - 1 && y > 0 && y < h - 1 {
                    let gx = abs(Int(luma[i + 1]) - Int(luma[i - 1]))
                    let gy = abs(Int(luma[i + w]) - Int(luma[i - w]))
                    if (gx + gy) > 22 { paint(p, o, peakRGB) }
                }
            }
        }
        return Processed(image: ctx.makeImage() ?? displaySource, histogram: hist, waveform: wave, vectorscope: vec)
    }

    private static func context(_ w: Int, _ h: Int) -> CGContext? {
        return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                         space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func paint(_ p: UnsafeMutablePointer<UInt8>, _ o: Int, _ c: (UInt8, UInt8, UInt8)) {
        p[o] = c.0; p[o + 1] = c.1; p[o + 2] = c.2
    }

    /// Bands on the preview's 8-bit luma.
    private static func falseColor(_ v: Int) -> (UInt8, UInt8, UInt8) {
        switch v * 100 / 255 {
        case ..<3: return (110, 0, 160)
        case ..<10: return (0, 60, 220)
        case 40..<46: return (0, 180, 60)
        case 52..<58: return (240, 120, 170)
        case 90..<97: return (240, 220, 0)
        case 97...: return (230, 0, 0)
        default: return (UInt8(v), UInt8(v), UInt8(v))
        }
    }

    private static func waveformLuma(_ luma: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        let ww = 256, wh = 128
        guard let ctx = context(ww, wh), let base = ctx.data else { return nil }
        let p = base.bindMemory(to: UInt8.self, capacity: ww * wh * 4)
        for i in 0..<(ww * wh) { p[i * 4 + 3] = 190 }
        for y in stride(from: 0, to: h, by: 2) {
            for x in 0..<w {
                let col = x * ww / w
                let row = (255 - Int(luma[y * w + x])) * (wh - 1) / 255
                let o = (row * ww + col) * 4
                p[o + 1] = UInt8(min(255, Int(p[o + 1]) + 60))
                p[o + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    private static func waveformRGBParade(_ sp: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int) -> CGImage? {
        let ww = 255, wh = 128
        let third = ww / 3
        guard let ctx = context(ww, wh), let base = ctx.data else { return nil }
        let p = base.bindMemory(to: UInt8.self, capacity: ww * wh * 4)
        for i in 0..<(ww * wh) { p[i * 4 + 3] = 200 }
        for y in stride(from: 0, to: h, by: 3) {
            for x in stride(from: 0, to: w, by: 2) {
                let idx = (y * w + x) * 4
                let r = Int(sp[idx])
                let g = Int(sp[idx + 1])
                let b = Int(sp[idx + 2])
                let subX = x * third / w

                let rr = (255 - r) * (wh - 1) / 255
                let ro = (rr * ww + subX) * 4
                p[ro] = UInt8(min(255, Int(p[ro]) + 70)); p[ro + 3] = 255

                let gr = (255 - g) * (wh - 1) / 255
                let go = (gr * ww + third + subX) * 4
                p[go + 1] = UInt8(min(255, Int(p[go + 1]) + 70)); p[go + 3] = 255

                let br = (255 - b) * (wh - 1) / 255
                let bo = (br * ww + third * 2 + subX) * 4
                p[bo + 2] = UInt8(min(255, Int(p[bo + 2]) + 70)); p[bo + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    private static func vectorscopeImage(_ sp: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int) -> CGImage? {
        let size = 128
        let half = Double(size) / 2.0
        guard let ctx = context(size, size), let base = ctx.data else { return nil }
        ctx.setFillColor(UIColor(white: 0, alpha: 0.72).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        // Reticle circle + crosshair + skin-tone line
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.22).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: 6, y: 6, width: size - 12, height: size - 12))
        ctx.move(to: CGPoint(x: half, y: 6)); ctx.addLine(to: CGPoint(x: half, y: CGFloat(size - 6)))
        ctx.move(to: CGPoint(x: 6, y: half)); ctx.addLine(to: CGPoint(x: CGFloat(size - 6), y: half))
        ctx.strokePath()

        // Skin tone indicator line (~123° in vectorscope UV space)
        ctx.setStrokeColor(UIColor(red: 1.0, green: 0.78, blue: 0.45, alpha: 0.45).cgColor)
        ctx.move(to: CGPoint(x: half, y: half))
        ctx.addLine(to: CGPoint(x: half - 36, y: half - 46))
        ctx.strokePath()

        let p = base.bindMemory(to: UInt8.self, capacity: size * size * 4)
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 4) {
                let idx = (y * w + x) * 4
                let r = Double(sp[idx])
                let g = Double(sp[idx + 1])
                let b = Double(sp[idx + 2])
                let cb = -0.168736 * r - 0.331264 * g + 0.5 * b
                let cr = 0.5 * r - 0.418688 * g - 0.081312 * b
                let px = Int(round(half + cb * 0.45))
                let py = Int(round(half - cr * 0.45))
                if px >= 1 && px < size - 1 && py >= 1 && py < size - 1 {
                    let o = (py * size + px) * 4
                    p[o] = UInt8(min(255, Int(p[o]) + Int(r * 0.35)))
                    p[o + 1] = UInt8(min(255, Int(p[o + 1]) + Int(g * 0.35)))
                    p[o + 2] = UInt8(min(255, Int(p[o + 2]) + Int(b * 0.35)))
                    p[o + 3] = 255
                }
            }
        }
        return ctx.makeImage()
    }
}
