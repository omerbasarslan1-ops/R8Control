import UIKit

struct Assists {
    var zebra = 0          // threshold in percent, 0 = off
    var peaking = false
    var falseColor = false
    var mono = false
    var histogram = false
    var waveform = false
    var lutName: String = LUTManager.offName
    var lutIntensity: Float = 1.0

    var hasLUT: Bool { return lutName != LUTManager.offName && lutIntensity > 0.001 }
    var needsPixels: Bool { return zebra > 0 || peaking || falseColor || mono || histogram || waveform }
}

struct Processed {
    let image: CGImage
    let histogram: [Int]?
    let waveform: CGImage?
}

enum Imaging {
    static func process(_ source: CGImage, _ a: Assists, maxWidth: Int) -> Processed {
        // Compute scopes/peaking/zebra from the camera signal, then apply the preview LUT cleanly.
        let lumaBase = source
        if !a.needsPixels {
            let finalImage = a.hasLUT
                ? LUTManager.shared.apply(lumaBase, lutName: a.lutName, intensity: a.lutIntensity)
                : lumaBase
            return Processed(image: finalImage, histogram: nil, waveform: nil)
        }

        let displaySource = a.hasLUT
            ? LUTManager.shared.apply(source, lutName: a.lutName, intensity: a.lutIntensity)
            : source

        let w = min(displaySource.width, maxWidth)
        let h = displaySource.height * w / displaySource.width
        guard w > 2, h > 2,
              let ctx = context(w, h), let base = ctx.data,
              let scopeCtx = context(w, h), let scopeBase = scopeCtx.data else {
            return Processed(image: displaySource, histogram: nil, waveform: nil)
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
        let wave = a.waveform ? waveform(luma, w, h) : nil

        let threshold = a.zebra * 255 / 100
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
                if a.peaking && x < w - 1 && y < h - 1 {
                    let edge = abs(v - Int(luma[i + 1])) + abs(v - Int(luma[i + w]))
                    if edge > 40 { paint(p, o, (255, 45, 45)) }
                }
            }
        }
        return Processed(image: ctx.makeImage() ?? displaySource, histogram: hist, waveform: wave)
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

    private static func waveform(_ luma: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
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
}
