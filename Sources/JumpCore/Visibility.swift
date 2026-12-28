import CoreGraphics

/// Decides what the user can see, and where a click reaches it.
public enum Visibility {
    public static let minimumSide: CGFloat = 4

    /// The part of `frame` inside `clip`, or nil when it is hidden or too small to be a target.
    public static func visiblePart(of frame: CGRect, in clip: CGRect, minimumSide: CGFloat = minimumSide) -> CGRect? {
        guard frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite
        else { return nil }
        let part = frame.intersection(clip)
        guard !part.isNull, part.width >= minimumSide, part.height >= minimumSide else { return nil }
        return part
    }

    /// A point of `rect` that is on a display and under none of the `occluders`:
    /// the centre when possible, else a point near an edge. Nil when it is all covered.
    public static func clickPoint(in rect: CGRect, screens: [CGRect], occluders: [CGRect]) -> CGPoint? {
        for (fx, fy) in [(0.5, 0.5), (0.2, 0.5), (0.8, 0.5), (0.5, 0.2), (0.5, 0.8),
                         (0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9)] {
            let point = CGPoint(x: rect.minX + rect.width * fx, y: rect.minY + rect.height * fy)
            if screens.contains(where: { $0.contains(point) }), !occluders.contains(where: { $0.contains(point) }) {
                return point
            }
        }
        return nil
    }

    /// False when other windows cover all of `frame`: then asking its app for controls is lost time.
    public static func isPartlyVisible(_ frame: CGRect, screens: [CGRect], occluders: [CGRect]) -> Bool {
        // The free part, if any, has an edge at an occluder, a display or the frame itself,
        // so one test point per cell of that grid is exact.
        func cuts(_ low: CGFloat, _ high: CGFloat, _ edges: [CGFloat]) -> [CGFloat] {
            let c = ([low, high] + edges.filter { $0 > low && $0 < high }).sorted()
            return zip(c, c.dropFirst()).filter { $1 - $0 >= minimumSide }.map { ($0 + $1) / 2 }
        }
        let near = occluders.filter { $0.intersects(frame) }
        let all = near + screens
        let xs = cuts(frame.minX, frame.maxX, all.flatMap { [$0.minX, $0.maxX] })
        let ys = cuts(frame.minY, frame.maxY, all.flatMap { [$0.minY, $0.maxY] })
        return xs.contains { x in ys.contains { y in
            let p = CGPoint(x: x, y: y)
            return screens.contains { $0.contains(p) } && !near.contains { $0.contains(p) }
        } }
    }

    /// True when two boxes are the same thing on the screen (a link and the text in it).
    public static func isSameTarget(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        guard !common.isNull else { return false }
        let smaller = min(a.width * a.height, b.width * b.height)
        let larger = max(a.width * a.height, b.width * b.height)
        guard smaller > 0 else { return true }
        return common.width * common.height >= 0.8 * smaller && smaller >= 0.5 * larger
    }

    /// Indexes of the boxes to keep, in order. The first of two equal targets wins.
    public static func withoutDuplicates(_ rects: [CGRect]) -> [Int] {
        // A grid keeps this quick with thousands of boxes. Equal targets have near centres
        // or overlap, so each box is stored in every cell that it touches near its centre.
        let cell: CGFloat = 40
        struct Cell: Hashable { let x: Int, y: Int }
        func cells(_ r: CGRect) -> [Cell] {
            let x = Int((r.midX / cell).rounded(.down)), y = Int((r.midY / cell).rounded(.down))
            return (-1...1).flatMap { dx in (-1...1).map { dy in Cell(x: x + dx, y: y + dy) } }
        }
        var grid: [Cell: [Int]] = [:]
        var kept: [Int] = []
        for (index, rect) in rects.enumerated() {
            let home = Cell(x: Int((rect.midX / cell).rounded(.down)), y: Int((rect.midY / cell).rounded(.down)))
            if (grid[home] ?? []).contains(where: { isSameTarget(rects[$0], rect) }) { continue }
            kept.append(index)
            for c in cells(rect) { grid[c, default: []].append(index) }
        }
        return kept
    }
}
