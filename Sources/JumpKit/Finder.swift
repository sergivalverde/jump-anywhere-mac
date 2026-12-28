import AppKit
import JumpCore

/// Everything from "the shortcut was pressed" to "these are the targets".
public enum TargetFinder {
    public struct Result {
        public let targets: [Target]
        public let reports: [Scanner.AppReport]
        public let usedOCR: Bool
    }

    /// Blocks. Call it off the main thread.
    /// `image` is for tests: a picture of the only window, because that window can be covered on the screen.
    public static func find(_ mode: Mode, desktop: Desktop, windowsOnly: Bool = false,
                            image: ((CGRect) -> CGImage?)? = nil) -> Result {
        guard mode == .words else {
            let r = Scanner(desktop: desktop, mode: mode, budget: 0.6).run(windowsOnly: windowsOnly)
            return Result(targets: r.targets, reports: r.reports, usedOCR: false)
        }

        // Accessibility and OCR at the same time. OCR may take longer, but not without end.
        let read = Box<[OCR.Word]>()
        let done = DispatchGroup()
        let regions = image == nil ? desktop.screens : desktop.windows.map(\.frame)
        let lock = NSLock()
        var words: [OCR.Word] = []
        for region in regions {
            done.enter()
            DispatchQueue.global(qos: .userInteractive).async {
                if let picture = (image ?? OCR.capture)(region) {
                    let found = OCR.words(in: picture, region: region, fast: true)
                    lock.lock(); words += found; lock.unlock()
                }
                done.leave()
            }
        }
        let scan = Scanner(desktop: desktop, mode: mode, budget: 0.6).run(windowsOnly: windowsOnly)
        if done.wait(timeout: .now() + 1.0) == .success { lock.lock(); read.set(words); lock.unlock() }

        let extra = ocrTargets(read.get() ?? [], desktop: desktop, known: scan.targets.map(\.rect))
        // The front app first, then the others: it gets the shortest labels.
        let all = scan.targets + extra
        let front = desktop.frontPID
        return Result(targets: all.filter { $0.pid == front } + all.filter { $0.pid != front },
                      reports: scan.reports, usedOCR: read.get() != nil)
    }

    private static func ocrTargets(_ words: [OCR.Word], desktop: Desktop, known: [CGRect]) -> [Target] {
        let new = words.filter { word in
            let middle = CGPoint(x: word.rect.midX, y: word.rect.midY)
            return !known.contains { $0.contains(middle) || word.rect.contains(CGPoint(x: $0.midX, y: $0.midY)) }
        }
        return desktop.windows.flatMap { window in
            new.compactMap { word -> Target? in
                let point = Clicks.startOfWord(word.rect)
                guard window.frame.contains(point), !window.occluders.contains(where: { $0.contains(point) }),
                      let part = Visibility.visiblePart(of: word.rect, in: window.frame)
                else { return nil }
                return Target(kind: .click, source: .ocr, role: "OCR", rect: part, point: point,
                              pid: window.pid, element: nil, window: nil, windowFrame: window.frame, text: word.text)
            }
        }
    }
}
