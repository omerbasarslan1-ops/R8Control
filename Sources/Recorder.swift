import AVFoundation
import Photos
import UIKit

/// Records the clean live view preview on the phone (lower quality than the camera's card).
final class PreviewRecorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var start: CFTimeInterval = 0
    private var size = CGSize.zero
    private(set) var isRecording = false

    func begin() { isRecording = true; writer = nil }

    func append(_ image: CGImage) {
        guard isRecording else { return }
        if writer == nil { setUp(width: image.width / 2 * 2, height: image.height / 2 * 2) }
        guard let input = input, let adaptor = adaptor, input.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool else { return }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                               bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.draw(image, in: CGRect(origin: .zero, size: size))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(seconds: CACurrentMediaTime() - start, preferredTimescale: 600))
    }

    private func setUp(width: Int, height: Int) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("preview-\(Int(Date().timeIntervalSince1970)).mp4")
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        i.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        w.add(i)
        w.startWriting()
        w.startSession(atSourceTime: .zero)
        writer = w
        input = i
        size = CGSize(width: width, height: height)
        start = CACurrentMediaTime()
    }

    func finish(_ done: @escaping (String) -> Void) {
        isRecording = false
        guard let w = writer, let i = input else { done("Nothing recorded"); return }
        writer = nil
        i.markAsFinished()
        w.finishWriting {
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: w.outputURL)
            }) { ok, _ in
                DispatchQueue.main.async { done(ok ? "Preview clip saved to Photos" : "Could not save clip") }
            }
        }
    }
}
