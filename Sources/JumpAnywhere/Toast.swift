import AppKit

/// A short message near the bottom of the screen. It takes no focus and goes away alone.
final class Toast {
    private var panel: NSPanel?

    func show(_ text: String) {
        panel?.orderOut(nil)
        let label = NSTextField(wrappingLabelWithString: text)
        label.alignment = .center
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.preferredMaxLayoutWidth = 420
        let size = label.fittingSize
        let box = NSView(frame: CGRect(x: 0, y: 0, width: size.width + 32, height: size.height + 22))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        box.layer?.cornerRadius = 10
        label.frame = CGRect(x: 16, y: 11, width: size.width, height: size.height)
        box.addSubview(label)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let p = NSPanel(contentRect: CGRect(x: screen.midX - box.frame.width / 2, y: screen.minY + 90,
                                            width: box.frame.width, height: box.frame.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.contentView = box
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            p.orderOut(nil)
            if self?.panel === p { self?.panel = nil }
        }
    }
}
