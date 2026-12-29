import Combine
import SwiftUI
import XCTest
@testable import MorganizerLib

final class IslandModuleOrderTests: XCTestCase {
    private let orderKey = "se.golife.morganizer.islandModuleOrder"
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var settings: SettingsStore!
    private var registry: ModuleRegistry!

    override func setUpWithError() throws {
        suiteName = "island-order.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        settings = SettingsStore(defaults: defaults)
        registry = ModuleRegistry(settings: settings)
    }

    override func tearDown() {
        registry = nil
        settings = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
    }

    func testMissingAndEmptyOrdersUseAlphabeticalTitles() {
        registerTabs()
        XCTAssertNil(defaults.object(forKey: orderKey))
        XCTAssertEqual(settings.islandModuleOrder, [])
        XCTAssertEqual(visibleIDs, ["a", "b", "c"])

        settings.islandModuleOrder = []
        XCTAssertEqual(visibleIDs, ["a", "b", "c"])
    }

    func testMovePersistsAndPublishesIslandOrder() {
        registerTabs()
        var published: [[String]] = []
        var registryChanges = 0
        let orderSubscription = settings.islandModuleOrderChanged.sink { published.append($0) }
        let registrySubscription = registry.objectWillChange.sink { registryChanges += 1 }
        defer {
            orderSubscription.cancel()
            registrySubscription.cancel()
        }

        registry.moveIslandModule(id: "c", toIndex: 0)

        let expected = ["c", "a", "b"]
        XCTAssertEqual(visibleIDs, expected)
        XCTAssertEqual(defaults.stringArray(forKey: orderKey), expected)
        XCTAssertEqual(SettingsStore(defaults: defaults).islandModuleOrder, expected)
        XCTAssertEqual(registry.modules.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(registry.enabledModules().map(\.id), ["a", "b", "c"])
        XCTAssertEqual(published, [expected])
        XCTAssertEqual(registryChanges, 1)
    }

    func testMovePreservesSavedSlotsForHiddenDisabledAndUnknownIDs() {
        registerTabs()
        registry.register(TabModule(id: "d", title: "Delta"))
        registry.register(TabModule(id: "e", title: "Echo"))
        settings.islandModuleOrder = ["c", "b", "unknown", "a", "d"]
        settings.setModuleShownInIsland(id: "b", shown: false)
        settings.setModuleEnabled(id: "d", enabled: false)
        XCTAssertEqual(visibleIDs, ["c", "a", "e"])

        registry.moveIslandModule(id: "e", toIndex: 0)

        XCTAssertEqual(visibleIDs, ["e", "c", "a"])
        XCTAssertEqual(settings.islandModuleOrder, ["e", "b", "unknown", "c", "d", "a"])
        settings.setModuleShownInIsland(id: "b", shown: true)
        settings.setModuleEnabled(id: "d", enabled: true)
        XCTAssertEqual(visibleIDs, ["e", "b", "c", "d", "a"])
    }

    func testNewTabsAppendAlphabeticallyAfterSavedTabs() {
        settings.islandModuleOrder = ["c", "b"]
        registerTabs()
        registry.register(TabModule(id: "z", title: "Aardvark"))
        registry.register(TabModule(id: "x", title: "Aachen"))

        XCTAssertEqual(visibleIDs, ["c", "b", "x", "z", "a"])
        XCTAssertEqual(settings.islandModuleOrder, ["c", "b"])
    }

    func testDefaultsReadAndWriteSanitizeWhilePreservingUnknownIDs() {
        registerTabs()
        defaults.set([" c ", "", "b", "c", " \n ", "unknown", " b ", 42], forKey: orderKey)

        XCTAssertEqual(settings.islandModuleOrder, ["c", "b", "unknown"])
        XCTAssertEqual(visibleIDs, ["c", "b", "a"])

        settings.islandModuleOrder = [" unknown ", "\t", "a", "unknown", " c ", " a "]
        XCTAssertEqual(defaults.stringArray(forKey: orderKey), ["unknown", "a", "c"])
        XCTAssertEqual(settings.islandModuleOrder, ["unknown", "a", "c"])
        XCTAssertEqual(visibleIDs, ["a", "c", "b"])
    }

    func testInvalidMovesAndMovesToCurrentIndexAreNoOps() {
        registerTabs()
        settings.islandModuleOrder = ["a"]
        settings.setModuleShownInIsland(id: "b", shown: false)
        var notifications = 0
        let subscription = settings.islandModuleOrderChanged.sink { _ in notifications += 1 }
        defer { subscription.cancel() }

        registry.moveIslandModule(id: "unknown", toIndex: 1)
        registry.moveIslandModule(id: "b", toIndex: 0)
        registry.moveIslandModule(id: "a", toIndex: 0)
        registry.moveIslandModule(id: "a", toIndex: Int.min)
        registry.moveIslandModule(id: "c", toIndex: Int.max)

        XCTAssertEqual(settings.islandModuleOrder, ["a"])
        XCTAssertEqual(visibleIDs, ["a", "c"])
        XCTAssertEqual(notifications, 0)
    }

    func testOutOfRangeTargetsClampToFirstAndLastTabs() {
        registerTabs()
        registry.moveIslandModule(id: "a", toIndex: Int.max)
        XCTAssertEqual(visibleIDs, ["b", "c", "a"])
        registry.moveIslandModule(id: "c", toIndex: Int.min)
        XCTAssertEqual(visibleIDs, ["c", "b", "a"])
    }

    func testSelectionAndArrowNavigationUseReorderedTabs() {
        registerTabs()
        let viewModel = IslandViewModel()
        viewModel.selectedModuleID = "b"

        registry.moveIslandModule(id: "c", toIndex: 1)

        viewModel.selectedModuleID = IslandTabSelection.resolved(
            current: viewModel.selectedModuleID, visibleIDs: visibleIDs
        )
        XCTAssertEqual(viewModel.selectedModuleID, "b")
        XCTAssertEqual(IslandTabSelection.adjacent(
            current: viewModel.selectedModuleID, visibleIDs: visibleIDs, offset: -1
        ), "c")
        XCTAssertEqual(IslandTabSelection.adjacent(
            current: viewModel.selectedModuleID, visibleIDs: visibleIDs, offset: 1
        ), "a")
    }

    func testTabDragDefersPendingHoverExitUntilDragEnds() {
        let viewModel = IslandViewModel()
        viewModel.hoverEntered()
        waitForHoverTimer(after: MorganizerTheme.hoverEnterDelay)
        XCTAssertTrue(viewModel.expanded)

        viewModel.hoverExited()
        viewModel.beginTabDrag()
        waitForHoverTimer(after: MorganizerTheme.hoverExitGrace)
        XCTAssertTrue(viewModel.expanded)

        viewModel.endTabDrag()
        waitForHoverTimer(after: MorganizerTheme.hoverExitGrace)
        XCTAssertFalse(viewModel.expanded)
    }

    func testReturningInsideDuringTabDragCancelsDeferredHoverExit() {
        let viewModel = IslandViewModel()
        viewModel.hoverEntered()
        waitForHoverTimer(after: MorganizerTheme.hoverEnterDelay)

        viewModel.beginTabDrag()
        viewModel.hoverExited()
        waitForHoverTimer(after: MorganizerTheme.hoverExitGrace)
        XCTAssertTrue(viewModel.expanded)

        viewModel.hoverEntered()
        viewModel.endTabDrag()
        waitForHoverTimer(after: MorganizerTheme.hoverExitGrace)
        XCTAssertTrue(viewModel.expanded)
    }

    private var visibleIDs: [String] {
        registry.islandModules().map(\.id)
    }

    private func registerTabs() {
        registry.register(TabModule(id: "c", title: "Charlie"))
        registry.register(TabModule(id: "a", title: "Alpha"))
        registry.register(TabModule(id: "b", title: "Bravo"))
    }

    private func waitForHoverTimer(after delay: TimeInterval) {
        let elapsed = expectation(description: "hover timer elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.05) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 1)
    }

    private final class TabModule: MorganizerModule {
        let id: String
        let title: String
        let systemImage = "star"
        @Published var isEnabled = true

        init(id: String, title: String) {
            self.id = id
            self.title = title
        }

        func compactContent() -> some View { EmptyView() }
        func expandedContent() -> some View { Text(title) }
        func start() {}
        func stop() {}
    }
}
