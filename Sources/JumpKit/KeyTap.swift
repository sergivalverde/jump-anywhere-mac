import AppKit
import Carbon.HIToolbox

/// Listens to keys and clicks while the labels are up. The app in front keeps the focus,
/// so an open field or selection stays as it was.
public final class KeyTap {
    /// Returns true to keep the event from the app in front.
    private let handler: (NSEvent) -> Bool
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    public init?(handler: @escaping (NSEvent) -> Bool) {
        self.handler = handler
        let mask = [CGEventType.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                 eventsOfInterest: mask, callback: { _, type, event, me in
            let tap = Unmanaged<KeyTap>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard let e = NSEvent(cgEvent: event), tap.handler(e) else { return Unmanaged.passUnretained(event) }
            return nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return nil }
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    /// False when macOS took the tap away: then the keys go to the app again.
    var isAlive: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    public func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }
}
