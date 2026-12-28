import AppKit
import JumpCore
import ScreenCaptureKit
import Vision

/// Reads the words in the pictures of windows, on this Mac. The pictures live in memory only.
public enum OCR {
    public struct Word { public let text: String; public let rect: CGRect }

    /// The region is in top-left points. The result is empty without the Screen Recording permission.
    public static func capture(_ region: CGRect) -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        let done = DispatchSemaphore(value: 0)
        let box = Box<CGImage>()
        SCScreenshotManager.captureImage(in: region) { image, _ in box.set(image); done.signal() }
        _ = done.wait(timeout: .now() + 1)
        return box.get()
    }

    /// `fast` is what the app uses. Only the boxes matter here, not the exact letters, and on a 5K display
    /// it finds as many words as the accurate level in half the time. The accurate level also needed
    /// 33 s the first time, while its model loaded.
    public static func words(in image: CGImage, region: CGRect, fast: Bool) -> [Word] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = fast ? .fast : .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["es-ES", "en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var result: [Word] = []
        for line in request.results ?? [] {
            guard let best = line.topCandidates(1).first, best.confidence >= 0.3 else { continue }
            for range in Words.ranges(in: best.string) {
                guard let r = Range(range, in: best.string), let box = try? best.boundingBox(for: r) else { continue }
                result.append(Word(text: String(best.string[r]), rect: Geometry.fromVision(box.boundingBox, region: region)))
            }
        }
        return result
    }
}

/// A value handed over from another thread.
final class Box<T> {
    private let lock = NSLock()
    private var value: T?
    func set(_ v: T?) { lock.lock(); value = v; lock.unlock() }
    func get() -> T? { lock.lock(); defer { lock.unlock() }; return value }
}
