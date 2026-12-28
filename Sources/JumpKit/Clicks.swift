import AppKit
import JumpCore

/// Acts on a target.
public enum Clicks {
    /// Just inside the left edge: a click there puts the cursor before the word.
    static func startOfWord(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.minX + 1, y: rect.midY) }

    /// Real mouse events, not AXPress: many web buttons listen for the pointer only.
    /// `raise` is false in tests, which must not take the focus.
    public static func perform(_ target: Target, right: Bool, raise: Bool = true) {
        AX.setGlobalTimeout(0.5)
        if raise, bringForward(target) { usleep(90_000) }
        if !right {
            switch target.kind {
            case .click, .panel: break
            // Chromium can say "focused" before the page has the focus, so there a click does it.
            case .field: if !isChromium(target.pid), focus(target) { return }
            case .caret(let location): if focus(target), placeCaret(target, location) { return }
            }
        }
        click(target.point, right: right)
    }

    private static func isChromium(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map(ChromiumSwitch.isChromium) ?? false
    }

    private static func focus(_ target: Target) -> Bool {
        guard let element = target.element else { return false }
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        return AX.get(element, kAXFocusedAttribute) as? Bool == true
    }

    private static func placeCaret(_ target: Target, _ location: Int) -> Bool {
        guard let element = target.element else { return false }
        AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString,
                                     AX.value(CFRange(location: location, length: 0)))
        guard let now = AX.range(AX.get(element, kAXSelectedTextRangeAttribute)) else { return false }
        return now.location == location && now.length == 0
    }

    /// The first click on a window at the back only activates it, so bring it forward before.
    /// True when something had to move.
    private static func bringForward(_ target: Target) -> Bool {
        guard let frame = target.windowFrame else { return false }  // menu bar, Dock
        let app = AXUIElementCreateApplication(target.pid)
        var moved = false
        let window = target.window ?? AX.elements(app, kAXWindowsAttribute).first { AX.frame($0) == frame }
        if let window, AX.get(window, kAXMainAttribute) as? Bool != true {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            moved = true
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid {
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            moved = true
        }
        return moved
    }

    private static func click(_ point: CGPoint, right: Bool) {
        // A private source and no flags: a Shift or ⌃⌥ that is still down does not change the click.
        let source = CGEventSource(stateID: .privateState)
        let button: CGMouseButton = right ? .right : .left
        for type in [CGEventType.mouseMoved, right ? .rightMouseDown : .leftMouseDown, right ? .rightMouseUp : .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
            else { continue }
            event.flags = []
            if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
            event.post(tap: .cghidEventTap)
            usleep(8_000)
        }
    }
}
