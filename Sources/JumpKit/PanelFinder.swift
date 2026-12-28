import AppKit
import JumpCore

/// Finds the panels of one window that scroll.
/// 1. AppKit and WebKit: scroll areas whose content does not fit.
/// 2. Chromium and Electron: boxes with content that is scrolled out (see `Panels.isScrolledOut`).
/// 3. Panes that are missing in the window's tree (some in cmux): ask what lies at points of the free space.
/// 4. A window where nothing was found: the whole window.
final class PanelFinder {
    private let app: AXUIElement, pid: pid_t, screens: [CGRect], deadline: CFAbsoluteTime
    private let isChromium: Bool, isTerminal: Bool
    private(set) var visited = 0

    /// Their text area takes the wheel also when a full-screen program shows no more than one page.
    private static let terminals: Set<String> = [
        "com.cmuxterm.app", "com.cmuxterm.app.nightly", "com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
    ]
    static func isTerminal(_ pid: pid_t) -> Bool {
        terminals.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
    }
    private static let attributes = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray

    init(app: AXUIElement, pid: pid_t, screens: [CGRect], deadline: CFAbsoluteTime) {
        self.app = app
        self.pid = pid
        self.screens = screens
        self.deadline = deadline
        let running = NSRunningApplication(processIdentifier: pid)
        isChromium = running.map(ChromiumSwitch.isChromium) ?? false
        isTerminal = PanelFinder.isTerminal(pid)
    }

    private var expired: Bool { CFAbsoluteTimeGetCurrent() > deadline }

    private final class Box {
        let element: AXUIElement, role: String, rect: CGRect, parent: Box?, inWeb: Bool
        var scrolls = false
        var isPartOf: Box?
        init(_ element: AXUIElement, _ role: String, _ rect: CGRect, _ parent: Box?, inWeb: Bool) {
            self.element = element; self.role = role; self.rect = rect; self.parent = parent; self.inWeb = inWeb
        }
    }

    func panels(window: AXUIElement, frame: CGRect, occluders: [CGRect]) -> [Target] {
        var boxes: [Box] = []
        var queue: [(AXUIElement, Box?)] = [(window, nil)]
        var head = 0
        while head < queue.count, !expired {
            let (element, parent) = queue[head]
            head += 1
            visited += 1
            guard let v = AX.getMany(element, PanelFinder.attributes), v.count == 4,
                  let rect = AX.rect(position: v[1], size: v[2]) else { continue }
            let role = v[0] as? String ?? ""
            let children = v[3] as? [AXUIElement] ?? []
            if let parent, parent.inWeb, Panels.isScrolledOut(rect, of: parent.rect) {
                // An empty box at an edge is a placeholder, not content that is scrolled out.
                if !parent.scrolls, parent.isPartOf == nil, !children.isEmpty || role == "AXStaticText" { mark(parent) }
                continue
            }
            // Nothing inside a small box is a panel. Boxes without any size can still have big children.
            if rect.width > 0 || rect.height > 0, !Panels.isBigEnough(rect) { continue }
            guard rect.isEmpty || rect.intersects(frame) else { continue }
            let web = parent?.inWeb == true || (isChromium && role == "AXWebArea")
            let box = rect.isEmpty ? parent : Box(element, role, rect, parent, inWeb: web)
            if let box, !rect.isEmpty {
                boxes.append(box)
                if !web { box.scrolls = nativeScrolls(box, children) }
            }
            queue += children.map { ($0, box) }
        }

        var found = boxes.filter(\.scrolls)
        found += atFreePoints(frame: frame, occluders: occluders, known: found.map(\.rect))
        if found.isEmpty, frame.width >= 300, frame.height >= 200, !expired {
            found = [Box(window, "AXWindow", frame, nil, inWeb: false)]
        }
        // Inner boxes first, so of a panel and its thin wrapper the exact one stays.
        let sorted = found.compactMap { box -> (Box, CGRect)? in
            Visibility.visiblePart(of: box.rect, in: frame).flatMap { Panels.isBigEnough($0) ? (box, $0) : nil }
        }
        let shown = Panels.distinct(sorted.map(\.1)).map { sorted[$0] }
        let rects = shown.map(\.1)
        return shown.enumerated().compactMap { i, item in
            guard let point = Panels.wheelPoint(i, of: rects, screens: screens, occluders: occluders) else { return nil }
            return Target(kind: .panel, source: .accessibility, role: item.0.role, rect: item.1, point: point,
                          pid: pid, element: item.0.element, window: window, windowFrame: frame)
        }
    }

    /// Content is scrolled out of `box`. The box that scrolls can be one round it: with some padding,
    /// or a larger one that says so in its class (an editor with a title above the text, for example).
    private func mark(_ box: Box) {
        box.scrolls = true
        var best = box, outer = box
        while let next = outer.parent, next.inWeb, Panels.isWrapper(next.rect, of: box.rect) {
            outer = next
            let classes = AX.get(next.element, "AXDOMClassList") as? [String] ?? []
            if next.rect.height - box.rect.height <= 20 || classes.contains(where: { $0.lowercased().contains("scroll") }) { best = next }
        }
        if best !== box { box.scrolls = false; best.scrolls = true; box.isPartOf = best }
    }

    private func nativeScrolls(_ box: Box, _ children: [AXUIElement]) -> Bool {
        if isTerminal, box.role == "AXTextArea" { return !hasScrollingParent(box) }
        guard box.role == "AXScrollArea" || (box.role == "AXGroup" && AX.element(box.element, kAXVerticalScrollBarAttribute) != nil)
        else { return false }
        if isChromium, children.count == 1, AX.get(children[0], kAXRoleAttribute) as? String == "AXWebArea" {
            return false  // the page decides, not the frame round it
        }
        if children.isEmpty { return true }  // it tells nothing about its content
        // The first and the last ones are enough, and a list can have thousands.
        let some = children.count > 12 ? Array(children.prefix(6) + children.suffix(6)) : children
        return Panels.overflows(box.rect, content: some.compactMap { child in
            AX.get(child, kAXRoleAttribute) as? String == "AXScrollBar" ? nil : AX.frame(child)
        })
    }

    private func hasScrollingParent(_ box: Box) -> Bool {
        var parent = box.parent
        while let p = parent { if p.scrolls { return true }; parent = p.parent }
        return false
    }

    private func atFreePoints(frame: CGRect, occluders: [CGRect], known: [CGRect]) -> [Box] {
        var known = known, result: [Box] = []
        let grid = [0.5, 0.25, 0.75].flatMap { y in [0.5, 0.15, 0.85, 0.32, 0.68].map { x in (x, y) } }
        for (fx, fy) in grid {
            let p = CGPoint(x: frame.minX + frame.width * fx, y: frame.minY + frame.height * fy)
            guard !expired, !(known + occluders).contains(where: { $0.contains(p) }) else { continue }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &hit) == .success else { continue }
            for _ in 0..<12 {
                guard let element = hit, let role = AX.get(element, kAXRoleAttribute) as? String, role != "AXWindow" else { break }
                visited += 1
                if role == "AXScrollArea" || (isTerminal && role == "AXTextArea"), let rect = AX.frame(element), Panels.isBigEnough(rect),
                   rect.contains(p) {
                    let box = Box(element, role, rect, nil, inWeb: false)
                    if nativeScrolls(box, AX.elements(element, kAXChildrenAttribute)) {
                        result.append(box)
                        known.append(rect)
                        break
                    }
                }
                hit = AX.element(element, kAXParentAttribute)
            }
        }
        return result
    }
}
