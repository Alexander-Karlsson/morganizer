import EventKit
import SwiftUI
import XCTest
@testable import MorganizerLib

private final class MockFocusCalendar: FocusCalendarProviding {
    var loadResult: FocusCalendarLoadResult = .notDetermined
    var requestAccessResult = true
    private(set) var loadCount = 0
    private(set) var requestCount = 0
    private(set) var observeCount = 0
    private(set) var stopObserveCount = 0
    private var changeHandler: (() -> Void)?

    func loadNextEvent(after date: Date, completion: @escaping (FocusCalendarLoadResult) -> Void) {
        loadCount += 1
        DispatchQueue.main.async {
            completion(self.loadResult)
        }
    }

    func requestCalendarAccess(completion: @escaping (Bool) -> Void) {
        requestCount += 1
        DispatchQueue.main.async {
            completion(self.requestAccessResult)
        }
    }

    func startObservingCalendarChanges(_ handler: @escaping () -> Void) {
        observeCount += 1
        changeHandler = handler
    }

    func stopObservingCalendarChanges() {
        stopObserveCount += 1
        changeHandler = nil
    }

    func fireStoreChanged() {
        changeHandler?()
    }
}

final class FocusTimeFormattingTests: XCTestCase {
    func testClockStringFormatsMinutesAndSeconds() {
        XCTAssertEqual(FocusTimeFormatting.clockString(totalSeconds: 0), "00:00")
        XCTAssertEqual(FocusTimeFormatting.clockString(totalSeconds: 65), "01:05")
        XCTAssertEqual(FocusTimeFormatting.clockString(totalSeconds: 25 * 60), "25:00")
    }

    func testClockStringClampsNegative() {
        XCTAssertEqual(FocusTimeFormatting.clockString(totalSeconds: -5), "00:00")
    }
}

final class FocusModuleTests: XCTestCase {
    func testStartStopLifecycle() {
        let calendar = MockFocusCalendar()
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        module.start()
        module.start()
        module.stop()
        module.stop()
        XCTAssertTrue(module.isEnabled)
    }

    func testStartPauseResetFlow() {
        let module = FocusModule(
            selectedPreset: FocusTimerPreset(id: "t", title: "Test", durationSeconds: 10),
            calendarProbe: MockFocusCalendar(),
            calendarFallbackInterval: 10_000
        )
        XCTAssertEqual(module.remainingSeconds, 10)
        module.startTimer()
        XCTAssertEqual(module.phase, .running)
        module.pauseTimer()
        XCTAssertEqual(module.phase, .paused)
        module.startTimer()
        XCTAssertEqual(module.phase, .running)
        module.resetTimer()
        XCTAssertEqual(module.phase, .idle)
        XCTAssertEqual(module.remainingSeconds, 10)
    }

    func testCountdownReachesZero() {
        let module = FocusModule(
            selectedPreset: FocusTimerPreset(id: "t", title: "Test", durationSeconds: 3),
            calendarProbe: MockFocusCalendar(),
            calendarFallbackInterval: 10_000
        )
        module.startTimer()
        module.setTimerEndDateForTesting(Date().addingTimeInterval(-0.1))
        module.advanceOneSecondForTesting()
        XCTAssertEqual(module.remainingSeconds, 0)
        XCTAssertEqual(module.phase, .idle)
    }

    func testTimerUsesEndDateOnTick() {
        let module = FocusModule(
            selectedPreset: FocusTimerPreset(id: "t", title: "Test", durationSeconds: 10),
            calendarProbe: MockFocusCalendar(),
            calendarFallbackInterval: 10_000
        )
        module.startTimer()
        module.setTimerEndDateForTesting(Date().addingTimeInterval(4.2))
        module.advanceOneSecondForTesting()
        XCTAssertEqual(module.remainingSeconds, 5)
    }

    func testPauseSnapshotsRemainingFromEndDate() {
        let module = FocusModule(
            selectedPreset: FocusTimerPreset(id: "t", title: "Test", durationSeconds: 10),
            calendarProbe: MockFocusCalendar(),
            calendarFallbackInterval: 10_000
        )
        module.startTimer()
        module.setTimerEndDateForTesting(Date().addingTimeInterval(6.1))
        module.pauseTimer()
        XCTAssertEqual(module.phase, .paused)
        XCTAssertEqual(module.remainingSeconds, 7)
    }

    func testPresetChangeWhileIdleResetsRemaining() {
        let module = FocusModule(calendarProbe: MockFocusCalendar(), calendarFallbackInterval: 10_000)
        XCTAssertEqual(module.remainingSeconds, FocusTimerPreset.defaultPreset.durationSeconds)
        module.selectPreset(.catalog[1])
        XCTAssertEqual(module.remainingSeconds, 5 * 60)
    }

    func testPresetChangeWhileRunningKeepsRemaining() {
        let module = FocusModule(
            selectedPreset: FocusTimerPreset(id: "t", title: "Test", durationSeconds: 30),
            calendarProbe: MockFocusCalendar(),
            calendarFallbackInterval: 10_000
        )
        module.startTimer()
        module.setTimerEndDateForTesting(Date().addingTimeInterval(29))
        module.advanceOneSecondForTesting()
        XCTAssertEqual(module.remainingSeconds, 29)
        module.selectPreset(.catalog[1])
        XCTAssertEqual(module.remainingSeconds, 29)
    }

    func testCalendarNotDeterminedDoesNotMarkDenied() {
        let calendar = MockFocusCalendar()
        calendar.loadResult = .notDetermined
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        let done = expectation(description: "calendar refresh")
        module.refreshCalendar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertFalse(module.calendarAccessDenied)
            XCTAssertTrue(module.calendarAccessNotDetermined)
            XCTAssertTrue(module.nextEvent.isEmpty)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testCalendarDeniedDoesNotCrash() {
        let calendar = MockFocusCalendar()
        calendar.loadResult = .accessDenied
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        let done = expectation(description: "calendar refresh")
        module.refreshCalendar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertTrue(module.calendarAccessDenied)
            XCTAssertFalse(module.calendarAccessNotDetermined)
            XCTAssertTrue(module.nextEvent.isEmpty)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testCalendarShowsNextEvent() {
        let calendar = MockFocusCalendar()
        let start = Date().addingTimeInterval(3_600)
        calendar.loadResult = .loaded(NextCalendarEvent(title: "Stand-up", startDate: start))
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        let done = expectation(description: "event published")
        module.refreshCalendar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertEqual(module.nextEvent.title, "Stand-up")
            XCTAssertFalse(module.calendarAccessDenied)
            XCTAssertFalse(module.calendarAccessNotDetermined)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testRequestCalendarAccessRefreshesOnGrant() {
        let calendar = MockFocusCalendar()
        calendar.requestAccessResult = true
        calendar.loadResult = .loaded(NextCalendarEvent(title: "Sync", startDate: Date().addingTimeInterval(60)))
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        let done = expectation(description: "access and load")
        module.requestCalendarAccess()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(calendar.requestCount, 1)
            XCTAssertGreaterThanOrEqual(calendar.loadCount, 1)
            XCTAssertEqual(module.nextEvent.title, "Sync")
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testRequestCalendarAccessMarksDeniedWhenRejected() {
        let calendar = MockFocusCalendar()
        calendar.requestAccessResult = false
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        let done = expectation(description: "access rejected")
        module.requestCalendarAccess()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertTrue(module.calendarAccessDenied)
            XCTAssertFalse(module.calendarAccessNotDetermined)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testConformsToModuleContract() {
        let module = FocusModule()
        XCTAssertEqual(module.id, "focus")
        XCTAssertEqual(module.title, "Focus")
        _ = module.compactContent()
        _ = module.expandedContent()
        _ = module.settingsContent()
    }

    func testLiveCompactActivityOnlyWhileTimerRuns() {
        let module = FocusModule(calendarProbe: MockFocusCalendar(), calendarFallbackInterval: 10_000)
        XCTAssertFalse(module.showsCompactLiveActivity)
        module.startTimer()
        XCTAssertTrue(module.showsCompactLiveActivity)
        module.pauseTimer()
        XCTAssertFalse(module.showsCompactLiveActivity)
    }

    func testStartObservesStoreChangesAndStopRemovesObserver() {
        let calendar = MockFocusCalendar()
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        module.start()
        XCTAssertEqual(calendar.observeCount, 1)
        XCTAssertTrue(module.isCalendarFallbackPolling)
        module.stop()
        XCTAssertEqual(calendar.stopObserveCount, 1)
        XCTAssertFalse(module.isCalendarFallbackPolling)
        XCTAssertFalse(module.hasNextEventRefreshTimer)
    }

    func testStoreChangedNotificationRefreshesCalendar() {
        let calendar = MockFocusCalendar()
        calendar.loadResult = .loaded(NextCalendarEvent(title: "Stand-up", startDate: Date().addingTimeInterval(3_600)))
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 10_000)
        module.start()
        let initial = expectation(description: "initial load")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertGreaterThanOrEqual(calendar.loadCount, 1)
            XCTAssertEqual(module.nextEvent.title, "Stand-up")
            XCTAssertTrue(module.hasNextEventRefreshTimer)
            initial.fulfill()
        }
        wait(for: [initial], timeout: 2)

        calendar.loadResult = .loaded(NextCalendarEvent(title: "Review", startDate: Date().addingTimeInterval(1_800)))
        let loadsBeforeChange = calendar.loadCount
        calendar.fireStoreChanged()
        let refreshed = expectation(description: "store change refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertGreaterThan(calendar.loadCount, loadsBeforeChange)
            XCTAssertEqual(module.nextEvent.title, "Review")
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 2)
        module.stop()
    }

    func testFallbackTimerRefreshesCalendar() {
        let calendar = MockFocusCalendar()
        calendar.loadResult = .notDetermined
        let module = FocusModule(calendarProbe: calendar, calendarFallbackInterval: 0.2)
        module.start()
        let done = expectation(description: "fallback refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            XCTAssertGreaterThanOrEqual(calendar.loadCount, 2)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        module.stop()
    }
}

final class FocusCalendarProbeNotificationTests: XCTestCase {
    func testEventStoreChangedNotificationInvokesHandler() {
        let store = EKEventStore()
        let probe = FocusCalendarProbe(store: store)
        let fired = expectation(description: "EKEventStoreChanged")
        probe.startObservingCalendarChanges {
            fired.fulfill()
        }
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: store)
        wait(for: [fired], timeout: 2)
        probe.stopObservingCalendarChanges()
    }

    func testStoppedProbeIgnoresEventStoreChanged() {
        let store = EKEventStore()
        let probe = FocusCalendarProbe(store: store)
        var fireCount = 0
        probe.startObservingCalendarChanges {
            fireCount += 1
        }
        probe.stopObservingCalendarChanges()
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: store)
        let settled = expectation(description: "no delivery after stop")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertEqual(fireCount, 0)
            settled.fulfill()
        }
        wait(for: [settled], timeout: 2)
    }
}