import XCTest
@testable import MorganizerLib

final class IslandFileDragSessionTests: XCTestCase {
    func testLeftoverPasteboardFilesDoNotStartSessionOnClickDrag() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 4)
        session.mouseDown()
        let active = session.notePointerDrag(
            pasteboardChangeCount: 4,
            pasteboardHasFiles: true,
            leftButtonDown: true
        )
        XCTAssertFalse(active)
        XCTAssertFalse(session.isActive)
    }

    func testPlainMouseMoveDoesNotStartSession() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 2)
        let active = session.notePointerDrag(
            pasteboardChangeCount: 9,
            pasteboardHasFiles: true,
            leftButtonDown: false
        )
        XCTAssertFalse(active)
        XCTAssertFalse(session.isActive)
    }

    func testGenuineFileDragStartsWhenPasteboardChangeCountAdvances() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 3)
        session.mouseDown()
        XCTAssertFalse(session.isActive)

        let active = session.notePointerDrag(
            pasteboardChangeCount: 4,
            pasteboardHasFiles: true,
            leftButtonDown: true
        )
        XCTAssertTrue(active)
        XCTAssertTrue(session.isActive)
    }

    func testMouseUpEndsSessionAndRecordsPasteboardChangeCount() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 1)
        session.mouseDown()
        session.notePointerDrag(
            pasteboardChangeCount: 2,
            pasteboardHasFiles: true,
            leftButtonDown: true
        )
        XCTAssertTrue(session.isActive)

        session.mouseUp(pasteboardChangeCount: 2)
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.pasteboardChangeCountAtLastMouseUp, 2)

        session.mouseDown()
        XCTAssertFalse(
            session.notePointerDrag(
                pasteboardChangeCount: 2,
                pasteboardHasFiles: true,
                leftButtonDown: true
            )
        )
    }

    func testDraggingDestinationEnterStartsSessionOnlyWithFiles() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 8)
        XCTAssertFalse(session.draggingDestinationEntered(pasteboardHasFiles: false))
        XCTAssertTrue(session.draggingDestinationEntered(pasteboardHasFiles: true))
        XCTAssertTrue(session.isActive)
    }

    func testClickWithoutFilesNeverActivatesSession() {
        var session = IslandFileDragSession(pasteboardChangeCountAtLastMouseUp: 0)
        session.mouseDown()
        XCTAssertFalse(
            session.notePointerDrag(
                pasteboardChangeCount: 0,
                pasteboardHasFiles: false,
                leftButtonDown: true
            )
        )
        session.mouseUp(pasteboardChangeCount: 0)
        XCTAssertFalse(session.isActive)
    }
}
