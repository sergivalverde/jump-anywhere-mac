import ApplicationServices

/// Something that gets a label.
public struct Target {
    public enum Kind {
        /// A click at `point`.
        case click
        /// A text field: focus it.
        case field
        /// A position in an editable text: put the cursor there.
        case caret(Int)
        /// A panel to scroll.
        case panel
    }
    public enum Source: String { case accessibility, ocr }

    public var kind: Kind
    public var source: Source
    public var role: String
    /// Visible part, top-left coordinates.
    public var rect: CGRect
    /// Where a click reaches it.
    public var point: CGPoint
    public var pid: pid_t
    var element: AXUIElement?
    var window: AXUIElement?
    /// Nil for the menu bar and the Dock.
    var windowFrame: CGRect?
    /// The windows of an app, front to back.
    var windowOrder = 0
    /// What OCR read. For tests.
    public var text = ""
}
