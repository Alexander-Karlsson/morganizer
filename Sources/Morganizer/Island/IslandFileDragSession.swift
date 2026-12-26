import Foundation

/// Distinguishes a genuine file drag from leftover drag-pasteboard contents,
/// plain mouse moves, and click micro-drags.
public struct IslandFileDragSession: Equatable {
    public private(set) var isActive = false
    public private(set) var pasteboardChangeCountAtLastMouseUp: Int

    public init(pasteboardChangeCountAtLastMouseUp: Int = 0) {
        self.pasteboardChangeCountAtLastMouseUp = pasteboardChangeCountAtLastMouseUp
    }

    /// A new click or drag gesture started. Leftover pasteboard files stay ignored
    /// until the drag pasteboard writes a newer change count.
    public mutating func mouseDown() {
        isActive = false
    }

    /// Evaluate pointer motion while the button may be down.
    /// Mouse moves without the button, clicks, and stale pasteboard files do not start a session.
    @discardableResult
    public mutating func notePointerDrag(
        pasteboardChangeCount: Int,
        pasteboardHasFiles: Bool,
        leftButtonDown: Bool
    ) -> Bool {
        guard leftButtonDown else {
            isActive = false
            return false
        }
        guard pasteboardHasFiles else { return isActive }
        if pasteboardChangeCount != pasteboardChangeCountAtLastMouseUp {
            isActive = true
        }
        return isActive
    }

    /// AppKit reported a file drag entering a destination view.
    @discardableResult
    public mutating func draggingDestinationEntered(pasteboardHasFiles: Bool) -> Bool {
        if pasteboardHasFiles {
            isActive = true
        }
        return isActive
    }

    public mutating func mouseUp(pasteboardChangeCount: Int) {
        isActive = false
        pasteboardChangeCountAtLastMouseUp = pasteboardChangeCount
    }
}
