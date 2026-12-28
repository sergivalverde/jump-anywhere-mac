import AppKit
import JumpCore

public enum Mode: String, CaseIterable {
    case controls, words, scroll

    /// The order of the Tab key.
    var next: Mode { self == .controls ? .words : self == .words ? .scroll : .controls }
}

/// Walks the accessibility trees. Each app gets its own thread, and all of them stop at one deadline,
/// so an app that hangs costs its own labels and nothing more.
public final class Scanner {
    public struct AppReport {
        public let pid: pid_t
        public var visited = 0
        public var targets = 0
        public var milliseconds = 0.0
        public var finished = false
    }

    private let desktop: Desktop
    private let mode: Mode
    private let deadline: CFAbsoluteTime
    private let lock = NSLock()
    private var closed = false
    private var found: [pid_t: [Target]] = [:]
    private var reports: [pid_t: AppReport] = [:]

    /// `budget`: seconds until the scan stops with what it has.
    public init(desktop: Desktop, mode: Mode, budget: Double) {
        self.desktop = desktop
        self.mode = mode
        deadline = CFAbsoluteTimeGetCurrent() + budget
    }

    private var expired: Bool { CFAbsoluteTimeGetCurrent() > deadline }

    /// `only`: scan the windows of the desktop and nothing else (no menu bar, no Dock).
    public func run(windowsOnly: Bool = false) -> (targets: [Target], reports: [AppReport]) {
        AX.setGlobalTimeout(0.25)
        var order: [pid_t] = []
        for w in desktop.windows where !order.contains(w.pid) { order.append(w.pid) }
        if let front = desktop.frontPID, !windowsOnly {
            order.removeAll { $0 == front }
            order.insert(front, at: 0)
        }

        func launch(_ jobs: [() -> Void]) -> DispatchGroup {
            let group = DispatchGroup()
            for job in jobs {
                group.enter()
                // Own threads: a blocked app must not use up a shared pool.
                let thread = Thread { job(); group.leave() }
                thread.qualityOfService = .userInteractive
                thread.start()
            }
            return group
        }
        let begin = DispatchTime.now()
        var main: [() -> Void] = order.map { pid in { self.scanWindows(pid) } }
        var rest: [() -> Void] = []
        if mode == .controls, !windowsOnly {
            if let front = desktop.frontPID { main.append { self.scanMenuBar(front) } }
            rest = [{ self.scanDock() }] + statusItemJobs()
        }
        let windows = launch(main), icons = launch(rest)
        _ = windows.wait(timeout: .now() + max(0.01, deadline - CFAbsoluteTimeGetCurrent() + 0.02))
        // There is always some background app that does not answer. The labels do not wait for its icon.
        _ = icons.wait(timeout: begin + 0.12)

        lock.lock()
        closed = true
        // The front app first: it gets the shortest labels.
        let keys = order + found.keys.filter { !order.contains($0) }.sorted()
        // Several threads found them, so sort: the same window gets the same labels each time.
        func reads(_ a: Target, before b: Target) -> Bool {
            if a.windowOrder != b.windowOrder { return a.windowOrder < b.windowOrder }
            let line = ((a.rect.midY / 8).rounded(), (b.rect.midY / 8).rounded())
            return line.0 != line.1 ? line.0 < line.1 : a.rect.minX < b.rect.minX
        }
        let all = keys.flatMap { (found[$0] ?? []).sorted { reads($0, before: $1) } }
        let result = keys.compactMap { reports[$0] }
        lock.unlock()
        if mode == .scroll { return (all, result) }  // PanelFinder already chose
        return (Visibility.withoutDuplicates(all.map(\.rect)).map { all[$0] }, result)
    }

    private func add(_ targets: [Target], _ pid: pid_t) {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        found[pid, default: []] += targets
    }

    // MARK: Entry points

    private func scanWindows(_ pid: pid_t) {
        let start = CFAbsoluteTimeGetCurrent()
        if let app = NSRunningApplication(processIdentifier: pid) { ChromiumSwitch.enable(app) }
        let app = AXUIElementCreateApplication(pid)
        var mine = desktop.windows.filter { $0.pid == pid }
        var visited = 0, count = 0
        for (order, window) in AX.elements(app, kAXWindowsAttribute).enumerated() {
            guard !expired, let frame = AX.frame(window) else { continue }
            // The window server and Accessibility share no public id: pair them by frame, front to back.
            guard let i = mine.firstIndex(where: {
                abs($0.frame.minX - frame.minX) < 3 && abs($0.frame.minY - frame.minY) < 3
                    && abs($0.frame.width - frame.width) < 3 && abs($0.frame.height - frame.height) < 3
            }) else { continue }
            if mode == .scroll {
                let finder = PanelFinder(app: app, pid: pid, screens: desktop.screens, deadline: deadline)
                var panels = finder.panels(window: window, frame: frame, occluders: mine[i].occluders)
                for p in panels.indices { panels[p].windowOrder = order }
                mine.remove(at: i)
                visited += finder.visited
                count += panels.count
                add(panels, pid)
                continue
            }
            let walker = walk(window, clip: frame, occluders: mine[i].occluders, pid: pid, window: window, order: order)
            mine.remove(at: i)
            visited += walker.visited
            count += walker.count
        }
        lock.lock()
        if !closed {
            reports[pid] = AppReport(pid: pid, visited: visited, targets: count,
                                     milliseconds: (CFAbsoluteTimeGetCurrent() - start) * 1000, finished: !expired)
        }
        lock.unlock()
    }

    private func scanMenuBar(_ pid: pid_t) {
        guard let bar = AX.element(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else { return }
        addItems(AX.elements(bar, kAXChildrenAttribute), pid)
    }

    private func scanDock() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        for list in AX.elements(app, kAXChildrenAttribute) {
            addItems(AX.elements(list, kAXChildrenAttribute), dock.processIdentifier)
        }
    }

    /// Icons at the right of the menu bar. Each app owns its own.
    private func statusItemJobs() -> [() -> Void] {
        NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != getpid() && $0.processIdentifier > 0 && $0.activationPolicy != .prohibited }
            .map { app in {
                guard let bar = AX.element(AXUIElementCreateApplication(app.processIdentifier), "AXExtrasMenuBar") else { return }
                self.addItems(AX.elements(bar, kAXChildrenAttribute), app.processIdentifier)
            } }
    }

    private func addItems(_ items: [AXUIElement], _ pid: pid_t) {
        add(items.compactMap { item in
            guard !expired, let frame = AX.frame(item) else { return nil }
            return target(item, role: "AXMenuBarItem", kind: .click, frame: frame,
                          clip: .infinite, occluders: [], pid: pid, window: nil)
        }, pid)
    }

    private func target(_ element: AXUIElement, role: String, kind: Target.Kind, frame: CGRect, clip: CGRect,
                        occluders: [CGRect], pid: pid_t, window: AXUIElement?, windowFrame: CGRect? = nil) -> Target? {
        guard let part = Visibility.visiblePart(of: frame, in: clip),
              let point = Visibility.clickPoint(in: part, screens: desktop.screens, occluders: occluders)
        else { return nil }
        return Target(kind: kind, source: .accessibility, role: role, rect: part, point: point,
                      pid: pid, element: element, window: window,
                      windowFrame: window == nil ? nil : windowFrame)
    }

    // MARK: The walk

    private static let attributes = [
        kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXEnabledAttribute,
    ] as CFArray

    private static let controls: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider",
        "AXIncrementor", "AXDisclosureTriangle", "AXColorWell", "AXMenuItem", "AXMenuBarItem", "AXDockItem",
        "AXTab", "AXSwitch", "AXToggle", "AXDateField", "AXTimeField",
    ]
    private static let fields: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Plain boxes that are clickable only when the app says so (div buttons in web apps, icons in Finder).
    private static let maybe: Set<String> = ["AXGroup", "AXImage", "AXStaticText", "AXCell", "AXHeading", "AXUnknown"]
    private static let clickActions: Set<String> = ["AXPress", "AXOpen", "AXPick", "AXConfirm"]
    private static let clipping: Set<String> = ["AXScrollArea", "AXWebArea"]

    /// Breadth first, a few requests in flight: the app answers one by one, but it never waits for us.
    private func walk(_ root: AXUIElement, clip: CGRect, occluders: [CGRect], pid: pid_t,
                      window: AXUIElement, order: Int) -> (visited: Int, count: Int) {
        struct Node { let element: AXUIElement; let clip: CGRect; let inTable: Bool; let clickable: Bool }
        let state = NSCondition()
        var queue = [Node(element: root, clip: clip, inTable: false, clickable: false)]
        var head = 0, busy = 0, visited = 0, count = 0

        func visit(_ node: Node) -> ([Node], [Target]) {
            guard let v = AX.getMany(node.element, Scanner.attributes), v.count == 5 else { return ([], []) }
            let role = v[0] as? String ?? ""
            if role == "AXScrollBar" { return ([], []) }  // its arrows and empty parts say they are buttons
            let frame = AX.rect(position: v[1], size: v[2])
            // A box with a size and no visible part hides its children too, except in web pages,
            // where a child may stand outside its parent: there only scroll areas cut.
            var inner = node.clip
            if let frame, Scanner.clipping.contains(role) {
                guard let part = Visibility.visiblePart(of: frame, in: node.clip) else { return ([], []) }
                inner = part
            } else if let frame, frame.width > 0, frame.height > 0, role == "AXRow" || role == "AXCell",
                      Visibility.visiblePart(of: frame, in: node.clip) == nil {
                return ([], [])
            }

            var targets: [Target] = []
            var clickable = false
            let shown = frame.flatMap { Visibility.visiblePart(of: $0, in: node.clip) }
            if let frame, shown != nil {
                switch self.mode {
                case .controls:
                    let enabled = v[4] as? Bool ?? true
                    var kind: Target.Kind?
                    if Scanner.fields.contains(role) { kind = .field }
                    else if Scanner.controls.contains(role) { kind = .click }
                    else if role == "AXRow", node.inTable { kind = .click }
                    else if Scanner.maybe.contains(role), !node.clickable,
                            !Scanner.clickActions.isDisjoint(with: AX.actions(node.element)) { kind = .click }
                    if let kind, enabled {
                        clickable = role != "AXRow"
                        if let t = self.target(node.element, role: role, kind: kind, frame: frame, clip: node.clip,
                                               occluders: occluders, pid: pid, window: window, windowFrame: clip) { targets.append(t) }
                    }
                case .scroll: break
                case .words:
                    if Scanner.fields.contains(role) || role == "AXStaticText" {
                        targets = self.words(node.element, role: role, clip: node.clip, occluders: occluders, pid: pid, window: window, windowFrame: clip)
                    }
                }
            }
            // The text inside a text area is its own subtree in web apps: do not label it twice.
            if mode == .words, !targets.isEmpty { return ([], targets) }

            let isTable = role == "AXTable" || role == "AXOutline"
            var children = v[3] as? [AXUIElement] ?? []
            if isTable || role == "AXList" {
                // A list can have 100 000 rows. Ask for the ones on screen.
                let visible = AX.elements(node.element, isTable ? kAXVisibleRowsAttribute : kAXVisibleChildrenAttribute)
                if !visible.isEmpty { children = visible }
            }
            return (children.map {
                Node(element: $0, clip: inner, inTable: isTable || (node.inTable && role != "AXRow"),
                     clickable: clickable || node.clickable)
            }, targets)
        }

        func work() {
            state.lock()
            while true {
                while head == queue.count, busy > 0, !self.expired { state.wait(until: Date(timeIntervalSinceNow: 0.02)) }
                if head == queue.count || self.expired { break }
                let node = queue[head]
                head += 1
                busy += 1
                visited += 1
                state.unlock()
                var (children, targets) = visit(node)
                for i in targets.indices { targets[i].windowOrder = order }
                if !targets.isEmpty { self.add(targets, pid) }
                state.lock()
                queue += children
                count += targets.count
                busy -= 1
                state.broadcast()
            }
            state.broadcast()
            state.unlock()
        }
        DispatchQueue.concurrentPerform(iterations: 4) { _ in work() }
        state.lock(); defer { state.unlock() }
        return (visited, count)
    }

    // MARK: Words

    private func words(_ element: AXUIElement, role: String, clip: CGRect, occluders: [CGRect], pid: pid_t,
                       window: AXUIElement, windowFrame: CGRect) -> [Target] {
        let editable = role != "AXStaticText"
        // Chromium takes a selection from outside only in part: there a click is what works.
        let caret = editable && !(NSRunningApplication(processIdentifier: pid).map(ChromiumSwitch.isChromium) ?? false)
        var range: CFRange
        if editable, let visible = AX.range(AX.get(element, kAXVisibleCharacterRangeAttribute)), visible.length > 0 {
            range = visible
        } else {
            range = CFRange(location: 0, length: (AX.get(element, kAXNumberOfCharactersAttribute) as? Int) ?? 0)
        }
        var text = range.length > 0 ? AX.string(element, CFRange(location: range.location, length: min(range.length, 20000))) : nil
        if text == nil {
            text = AX.get(element, kAXValueAttribute) as? String
            range.location = 0
        }
        guard let text else { return [] }
        var result: [Target] = []
        var failures = 0
        for word in Words.ranges(in: text) {
            // An app that gives no word positions gets OCR instead. Ask twice, then stop.
            if expired || failures > 1 { break }
            let at = range.location + word.location
            guard let frame = AX.bounds(element, CFRange(location: at, length: word.length)) else { failures += 1; continue }
            if let t = target(element, role: role, kind: caret ? .caret(at) : .click, frame: frame, clip: clip,
                              occluders: occluders, pid: pid, window: window, windowFrame: windowFrame) {
                var t = t
                t.text = (text as NSString).substring(with: word)
                t.point = Clicks.startOfWord(t.rect)
                result.append(t)
            }
        }
        return result
    }
}
