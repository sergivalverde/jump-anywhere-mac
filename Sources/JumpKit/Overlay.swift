import AppKit
import JumpCore

/// Draws the labels. The windows never take focus and let every click through.
public final class Overlay {
    public enum Placement {
        /// Over everything, menus included.
        case onTop
        /// Just over one window, so whatever covers that window covers the labels too. For tests.
        case above(CGWindowID)
        /// Behind everything. For timings that nobody has to look at.
        case hidden
    }

    private var panels: [NSPanel] = []
    public var windowNumbers: [CGWindowID] { panels.map { CGWindowID($0.windowNumber) } }

    public init() {}

    public func show(_ rects: [CGRect], matcher: Matcher, mode: Mode, desktop: Desktop, placement: Placement = .onTop,
                     selected: Bool = false) {
        hide()
        for screen in desktop.screens {
            let view = LabelView(frame: CGRect(origin: .zero, size: screen.size))
            view.mode = mode
            view.selected = selected
            view.matcher = matcher
            view.items = rects.enumerated().compactMap { i, r in
                screen.intersects(r) ? (i, r.offsetBy(dx: -screen.minX, dy: -screen.minY)) : nil
            }
            let panel = NSPanel(contentRect: Geometry.flip(screen, primaryHeight: desktop.primaryHeight),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = view
            switch placement {
            case .onTop:
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
                panel.orderFrontRegardless()
            case .above(let id):
                panel.level = NSWindow.Level(rawValue: desktop.windows.first { $0.id == id }?.layer ?? 0)
                panel.order(.above, relativeTo: Int(id))
            case .hidden:
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.minimumWindow)) + 1)
                panel.orderFrontRegardless()
            }
            panel.displayIfNeeded()
            panels.append(panel)
        }
        CATransaction.flush()
    }

    /// The one panel that scrolls now: an outline and the keys that work.
    public func showSelected(_ rect: CGRect, desktop: Desktop, placement: Placement = .onTop) {
        show([rect], matcher: Matcher(labels: [""]), mode: .scroll, desktop: desktop, placement: placement, selected: true)
    }

    public func update(_ matcher: Matcher) {
        for panel in panels {
            guard let view = panel.contentView as? LabelView else { continue }
            view.matcher = matcher
            view.needsDisplay = true
        }
    }

    public func hide() {
        for panel in panels { panel.orderOut(nil) }
        panels = []
    }
}

private final class LabelView: NSView {
    var items: [(index: Int, rect: CGRect)] = []
    var matcher = Matcher(labels: [])
    var mode = Mode.controls
    var selected = false

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if selected { return drawSelected() }
        let size: CGFloat = mode == .controls ? 12 : mode == .words ? 10 : 26
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let done: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(0.35)]
        let letter = ("m" as NSString).size(withAttributes: normal)
        let fill = NSColor(srgbRed: 1, green: 0.85, blue: 0.25, alpha: 0.96)
        let line = NSColor(srgbRed: 0.45, green: 0.33, blue: 0, alpha: 0.9)
        let typed = matcher.typed.count

        for (index, rect) in items where matcher.isAlive(index) {
            let label = matcher.labels[index].uppercased()
            let box = CGSize(width: letter.width * CGFloat(label.count) + 5, height: letter.height + (mode == .controls ? 1 : -1))
            var origin = CGPoint(x: rect.minX, y: rect.midY - box.height / 2)
            if mode == .scroll {  // in the middle, with the edge of the panel
                origin.x = rect.midX - box.width / 2
                let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
                edge.lineWidth = 2
                fill.withAlphaComponent(0.8).setStroke(); edge.stroke()
            } else if rect.height > 60 { origin = CGPoint(x: rect.minX + 4, y: rect.minY + 4) }  // editors, big cards
            origin.x = min(max(origin.x, 0), bounds.width - box.width)
            origin.y = min(max(origin.y, 0), bounds.height - box.height)
            let frame = CGRect(origin: origin, size: box)
            let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            fill.setFill(); path.fill()
            line.setStroke(); path.lineWidth = 0.5; path.stroke()
            let text = NSMutableAttributedString(string: label, attributes: normal)
            if typed > 0 { text.addAttributes(done, range: NSRange(location: 0, length: min(typed, label.count))) }
            text.draw(at: CGPoint(x: frame.minX + 2.5, y: frame.minY + (box.height - letter.height) / 2))
        }
    }

    private func drawSelected() {
        guard let rect = items.first?.rect.intersection(bounds), !rect.isNull else { return }
        let color = NSColor(srgbRed: 1, green: 0.55, blue: 0.1, alpha: 1)
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
        edge.lineWidth = 4
        color.setStroke()
        edge.stroke()
        let text = NSAttributedString(string: "j ↓  k ↑   d/u ½   gg/G   esc", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.black])
        let size = text.size()
        guard size.width + 24 < rect.width else { return }
        let pill = CGRect(x: rect.maxX - size.width - 20, y: rect.maxY - size.height - 14, width: size.width + 12, height: size.height + 6)
        color.withAlphaComponent(0.95).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 3))
    }
}
