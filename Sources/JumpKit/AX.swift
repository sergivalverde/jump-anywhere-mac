import ApplicationServices
import AppKit

/// Thin helpers over the C Accessibility API.
enum AX {
    /// One slow answer costs at most this. The default of macOS is 6 seconds.
    static func setGlobalTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    static func get(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        (get(element, name) as? [AXUIElement]) ?? []
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = get(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    /// Several attributes in one round trip to the app.
    static func getMany(_ element: AXUIElement, _ names: CFArray) -> [CFTypeRef]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success else { return nil }
        return values as [CFTypeRef]?
    }

    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(element, &names) == .success ? (names as? [String]) ?? [] : []
    }

    static func rect(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s)
        else { return nil }
        return CGRect(origin: p, size: s)
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        rect(position: get(element, kAXPositionAttribute), size: get(element, kAXSizeAttribute))
    }

    static func range(_ value: CFTypeRef?) -> CFRange? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &r) ? r : nil
    }

    static func value(_ range: CFRange) -> AXValue {
        var r = range
        return AXValueCreate(.cfRange, &r)!
    }

    static func string(_ element: AXUIElement, _ range: CFRange) -> String? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, value(range), &result) == .success
        else { return nil }
        return result as? String
    }

    static func bounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, value(range), &result) == .success,
            let result, CFGetTypeID(result) == AXValueGetTypeID()
        else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &r), r.width > 0, r.height > 0 else { return nil }
        return r
    }
}

/// Electron and Chromium build their accessibility tree only when a client asks for it.
public enum ChromiumSwitch {
    private static let lock = NSLock()
    private static var cache: [String: Bool] = [:]
    private static var asked: Set<pid_t> = []

    public static func isChromium(_ app: NSRunningApplication) -> Bool {
        guard let path = app.bundleURL?.path else { return false }
        lock.lock(); defer { lock.unlock() }
        if let known = cache[path] { return known }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path + "/Contents/Frameworks")) ?? []
        let engines = ["Electron Framework", "Chromium", "Google Chrome", "Microsoft Edge", "Brave Browser", "Arc", "Vivaldi", "Opera"]
        let result = names.contains { n in n.hasSuffix(".framework") && engines.contains { n.hasPrefix($0) } }
        cache[path] = result
        return result
    }

    /// For apps that just started: they do not answer at once. The tree itself then needs about 2 s,
    /// so this runs long before the person asks for labels.
    public static func enableSoon(_ app: NSRunningApplication) {
        DispatchQueue.global(qos: .utility).async {
            guard isChromium(app) else { return }
            for _ in 0..<10 where !app.isTerminated {
                if enable(app) { return }
                lock.lock(); let known = asked.contains(app.processIdentifier); lock.unlock()
                if known { return }
                usleep(500_000)
            }
        }
    }

    /// Turns the tree on. True when this call did it.
    @discardableResult
    public static func enable(_ app: NSRunningApplication) -> Bool {
        guard isChromium(app) else { return false }
        // Electron takes the switch but never reports it as on, so remember who got it.
        lock.lock()
        let isNew = asked.insert(app.processIdentifier).inserted
        lock.unlock()
        guard isNew else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
            if (AX.get(element, name) as? Bool) == true { return true }
            // Electron takes the first one. Chrome and other Chromium browsers take the second one.
            if AXUIElementSetAttributeValue(element, name as CFString, kCFBooleanTrue) == .success { return true }
        }
        // It did not answer: ask again the next time.
        lock.lock(); asked.remove(app.processIdentifier); lock.unlock()
        return false
    }
}
