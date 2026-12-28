import AppKit
import Carbon.HIToolbox

/// A global shortcut. Carbon hot keys need no permission.
public struct Shortcut: Codable, Equatable {
    public var keyCode: UInt32
    public var modifiers: UInt32  // Carbon bits
    public var key: String        // what the key prints, for the menu

    public init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.key = key
    }

    /// From a key press in the settings. Nil without ⌃, ⌥ or ⌘, because it would eat a normal letter.
    public init?(event: NSEvent) {
        let m = Shortcut.carbon(event.modifierFlags)
        guard m & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
        let names: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥"]
        let key = names[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: UInt32(event.keyCode), modifiers: m, key: key)
    }

    public static func carbon(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.command) { m |= cmdKey }
        return UInt32(m)
    }

    public var text: String {
        let m = Int(modifiers)
        return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "")
            + (m & shiftKey != 0 ? "⇧" : "") + (m & cmdKey != 0 ? "⌘" : "") + key
    }

    public func matches(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
        UInt32(code) == keyCode && Shortcut.carbon(flags) == modifiers
    }

    public static let controls = Shortcut(keyCode: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | optionKey), key: "J")
    public static let words = Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey), key: "K")
    public static let scroll = Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey), key: "L")

    public static func standard(_ mode: Mode) -> Shortcut {
        switch mode {
        case .controls: return controls
        case .words: return words
        case .scroll: return scroll
        }
    }
}

public final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var installed: EventHandlerRef?

    public init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(me!).takeUnretainedValue().actions[id.id]?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &installed)
    }

    /// Replaces all shortcuts. Returns the ones that the system refused.
    @discardableResult
    public func set(_ list: [(Shortcut, () -> Void)]) -> [Shortcut] {
        clear()
        var refused: [Shortcut] = []
        for (i, (shortcut, action)) in list.enumerated() {
            let id = UInt32(i + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers,
                                             EventHotKeyID(signature: 0x4A414E59, id: id), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref); actions[id] = action } else { refused.append(shortcut) }
        }
        return refused
    }

    public func clear() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }
}
