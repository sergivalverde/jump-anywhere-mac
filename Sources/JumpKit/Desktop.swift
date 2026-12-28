import AppKit
import JumpCore

/// One window on the screen, as the window server sees it.
public struct ScreenWindow {
    public let id: CGWindowID
    public let pid: pid_t
    public let frame: CGRect  // top-left coordinates
    public let layer: Int
    /// The windows in front of this one.
    public var occluders: [CGRect] = []
}

public struct Desktop {
    public let screens: [CGRect]  // top-left coordinates
    public let primaryHeight: CGFloat
    /// Normal windows with a visible part, front to back.
    public let windows: [ScreenWindow]
    public let frontPID: pid_t?

    /// `only` is for tests: that window alone counts, also when others cover it.
    public static func current(only: CGWindowID? = nil) -> Desktop {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screens = NSScreen.screens.map { Geometry.flip($0.frame, primaryHeight: primaryHeight) }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var windows: [ScreenWindow] = []
        var above: [CGRect] = []
        let me = getpid()
        for info in list {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05
            else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            if let only, id != only { continue }
            // Floating panels count as windows. Menu bar, Dock and system overlays do not.
            if layer >= 0, layer < 20 || only != nil, frame.width >= 40, frame.height >= 20,
               Visibility.isPartlyVisible(frame, screens: screens, occluders: above) {
                windows.append(ScreenWindow(id: id, pid: pid, frame: frame, layer: layer, occluders: above))
            }
            // A see-through overlay over a whole display (a screen recorder, the Dock) covers nothing.
            let coversDisplay = screens.contains { frame.insetBy(dx: -1, dy: -1).contains($0) }
            if layer >= 0, !(layer > 0 && coversDisplay) { above.append(frame) }
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return Desktop(screens: screens, primaryHeight: primaryHeight, windows: windows, frontPID: front)
    }
}
