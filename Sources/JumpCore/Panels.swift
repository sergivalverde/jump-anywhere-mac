import CoreGraphics

/// Tells which boxes scroll, from frames alone: accessibility has no "scrollable" mark.
public enum Panels {
    public static let minimumWidth: CGFloat = 120, minimumHeight: CGFloat = 80

    public static func isBigEnough(_ r: CGRect) -> Bool { r.width >= minimumWidth && r.height >= minimumHeight }

    /// AppKit gives the full frame of the content, also outside the box.
    /// Content that ends right at an edge can go on: some lists show only their visible rows.
    public static func overflows(_ box: CGRect, content: [CGRect]) -> Bool {
        content.contains { c in
            guard c.height > 0, c.height < 1e8, c.intersects(box) else { return false }
            return c.minY < box.minY - 8 || c.maxY > box.maxY - 8
        }
    }

    /// Chromium cuts frames at the box that scrolls: a child that is scrolled out has no height
    /// and lies on the top or the bottom edge.
    public static func isScrolledOut(_ child: CGRect, of box: CGRect) -> Bool {
        child.height < 0.5 && child.width > 0 && box.height > 1
            && (abs(child.minY - box.minY) < 1.5 || abs(child.minY - box.maxY) < 1.5)
    }

    /// True when `outer` is the same panel as `inner` with some padding round it.
    public static func isWrapper(_ outer: CGRect, of inner: CGRect) -> Bool {
        outer.insetBy(dx: -1.5, dy: -1.5).contains(inner) && outer.width - inner.width <= 60
            && (abs(outer.minY - inner.minY) < 1.5 || abs(outer.maxY - inner.maxY) < 1.5)
    }

    /// Indexes of the panels to keep: one for each place. Of two almost equal boxes the first one wins.
    public static func distinct(_ rects: [CGRect]) -> [Int] {
        var kept: [Int] = []
        for (i, r) in rects.enumerated() where !kept.contains(where: { same(rects[$0], r) }) { kept.append(i) }
        return kept
    }
    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        let c = a.intersection(b)
        return !c.isNull && c.width * c.height >= 0.85 * max(a.width * a.height, b.width * b.height)
    }

    /// Where the wheel must turn for panel `index`: in it, but not in a smaller panel inside it.
    public static func wheelPoint(_ index: Int, of rects: [CGRect], screens: [CGRect], occluders: [CGRect]) -> CGPoint? {
        let box = rects[index]
        let inside = rects.enumerated().filter { $0.offset != index && $0.element.width * $0.element.height < box.width * box.height }.map(\.element)
        return Visibility.clickPoint(in: box, screens: screens, occluders: occluders + inside)
            ?? Visibility.clickPoint(in: box, screens: screens, occluders: occluders)
    }
}
