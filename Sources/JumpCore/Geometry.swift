import CoreGraphics

/// Two coordinate systems are in play.
/// Accessibility, CGWindow and mouse events: origin top-left of the primary display, y down.
/// AppKit windows and views: origin bottom-left of the primary display, y up.
/// Both are in points, so the scale of a display matters only for pictures.
public enum Geometry {
    /// Its own inverse.
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A Vision box (0...1, origin bottom-left of the picture) to global top-left points.
    /// `region` is the part of the desktop that the picture shows, so the scale cancels out.
    public static func fromVision(_ box: CGRect, region: CGRect) -> CGRect {
        CGRect(
            x: region.minX + box.minX * region.width,
            y: region.minY + (1 - box.maxY) * region.height,
            width: box.width * region.width,
            height: box.height * region.height)
    }

    /// Points to pixels inside a picture of `region`.
    public static func pixels(_ rect: CGRect, in region: CGRect, scale: CGFloat) -> CGRect {
        CGRect(
            x: (rect.minX - region.minX) * scale, y: (rect.minY - region.minY) * scale,
            width: rect.width * scale, height: rect.height * scale
        ).integral
    }
}
