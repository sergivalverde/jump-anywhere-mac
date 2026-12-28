import AppKit
import ScreenCaptureKit

/// Pictures for tests and proofs. The app itself has no code that saves a picture.
enum Pictures {
    static func content() -> SCShareableContent? {
        wait { done in SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { c, _ in done(c) } }
    }
    static func wait<T>(_ start: (@escaping (T?) -> Void) -> Void) -> T? {
        let s = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: T?
        start { out = $0; s.signal() }
        _ = s.wait(timeout: .now() + 5)
        return out
    }
    /// Only the given windows, also when others cover them. `region`: top-left points on the first display.
    static func take(_ ids: [CGWindowID], region: CGRect, scale: CGFloat = 2) -> CGImage? {
        guard let c = content(), let display = c.displays.first(where: { $0.frame.contains(CGPoint(x: region.midX, y: region.midY)) })
        else { return nil }
        let filter = SCContentFilter(display: display, including: c.windows.filter { ids.contains($0.windowID) })
        let config = SCStreamConfiguration()
        config.sourceRect = region.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(region.width * scale)
        config.height = Int(region.height * scale)
        config.showsCursor = false
        return wait { done in SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { i, _ in done(i) } }
    }
    static func save(_ image: CGImage, _ path: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
