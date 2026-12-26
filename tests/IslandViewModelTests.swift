import Combine
import XCTest
@testable import MorganizerLib

final class IslandViewModelTests: XCTestCase {
    func testToggleExpandedUpdatesPublishedState() {
        let model = IslandViewModel()
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.pinnedOpen)

        model.toggleExpanded()
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.pinnedOpen)

        model.toggleExpanded()
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.pinnedOpen)
    }

    func testCompactTapPinsOpen() {
        let model = IslandViewModel()
        model.compactTapped()
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.pinnedOpen)
    }

    func testCompactMediaArtworkTapOpensMediaTab() {
        let model = IslandViewModel()
        model.selectedModuleID = "clipboard"
        model.setCompactLiveActivity(true, moduleID: IslandViewModel.mediaModuleID)
        model.compactTapped(openingModuleID: IslandViewModel.mediaModuleID)
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.pinnedOpen)
        XCTAssertEqual(model.selectedModuleID, IslandViewModel.mediaModuleID)
        XCTAssertFalse(model.fileDragActive)
        XCTAssertNotEqual(model.selectedModuleID, IslandViewModel.shelfModuleID)
    }

    func testCompactTapElsewhereKeepsCurrentTab() {
        let model = IslandViewModel()
        model.selectedModuleID = "clipboard"
        model.setCompactLiveActivity(true, moduleID: IslandViewModel.mediaModuleID)
        model.compactTapped()
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(model.selectedModuleID, "clipboard")
    }

    func testCompactTapWhileIdleDoesNotForceMediaTab() {
        let model = IslandViewModel()
        model.selectedModuleID = "notes"
        model.setCompactLiveActivity(false, moduleID: nil)
        model.compactTapped()
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(model.selectedModuleID, "notes")
        XCTAssertNil(model.compactLiveModuleID)
    }

    func testRegularClickDoesNotSelectShelf() {
        let model = IslandViewModel()
        model.selectedModuleID = "media"
        model.compactTapped()
        XCTAssertEqual(model.selectedModuleID, "media")
        XCTAssertFalse(model.fileDragActive)
        XCTAssertFalse(model.fileDragSessionActive)
    }

    func testGenuineFileDragSessionFlagDoesNotByItselfChangeTab() {
        let model = IslandViewModel()
        model.selectedModuleID = "clipboard"
        model.compactTapped()
        model.setFileDragSessionActive(true)
        XCTAssertEqual(model.selectedModuleID, "clipboard")
        XCTAssertTrue(model.fileDragSessionActive)
        model.fileDragEntered()
        XCTAssertEqual(model.selectedModuleID, IslandViewModel.shelfModuleID)
        XCTAssertTrue(model.fileDragActive)
    }

    func testHoverEnterDebounced() {
        let model = IslandViewModel()
        model.hoverEntered()
        XCTAssertFalse(model.expanded)

        waitForMainQueue(after: 0.22)
        XCTAssertTrue(model.expanded)
        XCTAssertFalse(model.pinnedOpen)
    }

    func testBriefPassCancelsPendingExpansion() {
        let model = IslandViewModel()
        model.hoverEntered()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            model.hoverExited()
        }
        waitForMainQueue(after: 0.22)
        XCTAssertFalse(model.expanded)
    }

    func testHoverExitGraceCollapsesWhenUnpinned() {
        let model = IslandViewModel()
        model.hoverEntered()
        waitForMainQueue(after: 0.22)

        model.hoverExited()
        XCTAssertTrue(model.expanded)
        waitForMainQueue(after: 0.22)
        XCTAssertFalse(model.expanded)
    }

    func testReentryDuringGraceCancelsCollapse() {
        let model = IslandViewModel()
        model.hoverEntered()
        waitForMainQueue(after: 0.22)
        model.hoverExited()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            model.hoverEntered()
        }
        waitForMainQueue(after: 0.22)
        XCTAssertTrue(model.expanded)
    }

    private func waitForMainQueue(after delay: TimeInterval) {
        let checkpoint = expectation(description: "main queue checkpoint")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            checkpoint.fulfill()
        }
        wait(for: [checkpoint], timeout: 1)
    }

    func testHoverExitKeepsPinnedOpen() {
        let model = IslandViewModel()
        model.compactTapped()
        model.hoverExited()
        waitForMainQueue(after: 0.22)
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.pinnedOpen)
    }

    func testOpeningSettingsCollapsesAndUnpinsBeforePresentation() {
        let model = IslandViewModel()
        model.compactTapped()
        var presentations = 0
        model.openSettings {
            XCTAssertFalse(model.expanded)
            XCTAssertFalse(model.pinnedOpen)
            presentations += 1
        }
        XCTAssertEqual(presentations, 1)
    }

    func testOpeningSettingsCancelsPendingHoverExpansion() {
        let model = IslandViewModel()
        model.hoverEntered()
        model.openSettings {}

        let settled = expectation(description: "hover delay elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            XCTAssertFalse(model.expanded)
            settled.fulfill()
        }
        wait(for: [settled], timeout: 1)
    }

    func testPointerDownOutsideCollapses() {
        let model = IslandViewModel()
        model.compactTapped()
        model.pointerDownOutside()
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.pinnedOpen)
    }

    func testExpandInvokesWillExpandBeforePublishedState() {
        let model = IslandViewModel()
        var sawExpandedDuringCallback = true
        model.onWillExpand = {
            sawExpandedDuringCallback = model.expanded
        }
        model.compactTapped()
        XCTAssertFalse(sawExpandedDuringCallback)
        XCTAssertTrue(model.expanded)
    }

    func testFileDragEnterExpandsAndSelectsShelf() {
        let model = IslandViewModel()
        model.fileDragEntered()
        XCTAssertTrue(model.expanded)
        XCTAssertFalse(model.pinnedOpen)
        XCTAssertTrue(model.fileDragActive)
        XCTAssertEqual(model.selectedModuleID, IslandViewModel.shelfModuleID)
    }

    func testFileDragEnterIsImmediateAndDoesNotUseHoverDelay() {
        let model = IslandViewModel()
        model.selectedModuleID = "clipboard"
        let started = Date()
        model.setFileDragSessionActive(true)
        model.fileDragEntered()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.05)
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(model.selectedModuleID, IslandViewModel.shelfModuleID)
        XCTAssertTrue(model.fileDragActive)
    }

    func testFileDragExitCollapsesAfterStandardDelay() {
        let model = IslandViewModel()
        model.fileDragEntered()
        XCTAssertTrue(model.expanded)

        model.fileDragExited()
        XCTAssertTrue(model.expanded)
        waitForMainQueue(after: 0.22)
        XCTAssertFalse(model.expanded)
        XCTAssertFalse(model.fileDragActive)
    }

    func testFileDragDropKeepsShelfExpandedUntilPointerLeaves() {
        let model = IslandViewModel()
        model.fileDragEntered()
        model.fileDragDropped()
        XCTAssertTrue(model.expanded)
        XCTAssertEqual(model.selectedModuleID, IslandViewModel.shelfModuleID)
        XCTAssertFalse(model.fileDragActive)

        model.fileDragExited()
        XCTAssertTrue(model.expanded)

        model.hoverExited()
        waitForMainQueue(after: 0.22)
        XCTAssertFalse(model.expanded)
    }

    func testFileDragKeepsIslandExpandedWhilePointerIsInside() {
        let model = IslandViewModel()
        model.fileDragEntered()
        model.hoverExited()
        waitForMainQueue(after: 0.22)
        XCTAssertTrue(model.expanded)
        XCTAssertTrue(model.fileDragActive)
    }

    func testSelectionCanClearWhenNoIslandModulesRemain() {
        let model = IslandViewModel()
        model.selectedModuleID = "media"
        model.selectedModuleID = IslandTabSelection.resolved(
            current: model.selectedModuleID,
            visibleIDs: []
        )
        XCTAssertNil(model.selectedModuleID)
    }

    func testCompactLiveActivityPublishesModuleID() {
        let model = IslandViewModel()
        model.setCompactLiveActivity(true, moduleID: "media")
        XCTAssertTrue(model.compactLiveActivity)
        XCTAssertEqual(model.compactLiveModuleID, "media")
        model.setCompactLiveActivity(false, moduleID: "media")
        XCTAssertFalse(model.compactLiveActivity)
        XCTAssertNil(model.compactLiveModuleID)
    }

    func testCompactLiveActivityIgnoresDuplicateUpdates() {
        let model = IslandViewModel()
        model.setCompactLiveActivity(true, moduleID: "media")
        var publishCount = 0
        let cancellable = model.objectWillChange.sink { _ in
            publishCount += 1
        }
        model.setCompactLiveActivity(true, moduleID: "media")
        XCTAssertEqual(publishCount, 0)
        model.setCompactLiveActivity(false, moduleID: nil)
        XCTAssertGreaterThan(publishCount, 0)
        cancellable.cancel()
    }
}