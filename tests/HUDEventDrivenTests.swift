import AppKit
import CoreAudio
import CoreGraphics
import XCTest
@testable import MorganizerLib

private final class EventVolumeController: VolumeControlling, @unchecked Sendable {
    var snapshotValue = HUDVolumeSnapshot(scalar: 0.5, isMuted: false, canControl: true)
    private(set) var snapshotCount = 0

    func snapshot() -> HUDVolumeSnapshot {
        snapshotCount += 1
        return snapshotValue
    }

    func setVolumeScalar(_ scalar: Float) {
        snapshotValue = HUDVolumeSnapshot(
            scalar: scalar,
            isMuted: snapshotValue.isMuted,
            canControl: snapshotValue.canControl
        )
    }

    func setMuted(_ muted: Bool) {
        snapshotValue = HUDVolumeSnapshot(
            scalar: snapshotValue.scalar,
            isMuted: muted,
            canControl: snapshotValue.canControl
        )
    }
}

private final class EventBrightnessController: BrightnessControlling, @unchecked Sendable {
    var snapshotValue = HUDBrightnessSnapshot(scalar: 0.75, canControl: true)
    private(set) var snapshotCount = 0
    private(set) var invalidateCount = 0

    func snapshot() -> HUDBrightnessSnapshot {
        snapshotCount += 1
        return snapshotValue
    }

    func setBrightnessScalar(_ scalar: Float) {
        snapshotValue = HUDBrightnessSnapshot(scalar: scalar, canControl: true)
    }

    func invalidateDisplayCache() {
        invalidateCount += 1
    }
}

private final class FakeVolumeMonitor: VolumeChangeMonitoring {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var handler: (() -> Void)?

    func start(handler: @escaping () -> Void) {
        startCount += 1
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func fire() {
        handler?()
    }
}

private final class FakeDisplayListMonitor: DisplayListChangeMonitoring {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var handler: (() -> Void)?

    func start(handler: @escaping () -> Void) {
        startCount += 1
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func fire() {
        handler?()
    }
}

private final class FakeAudioPropertyListener: AudioPropertyListening {
    struct Registration: Equatable {
        var objectID: AudioObjectID
        var selector: AudioObjectPropertySelector
        var scope: AudioObjectPropertyScope
        var element: AudioObjectPropertyElement
    }

    private(set) var added: [Registration] = []
    private(set) var removed: [Registration] = []
    private var listeners: [(Registration, AudioObjectPropertyListenerBlock)] = []

    func addPropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        let registration = Self.registration(objectID: objectID, address: address)
        added.append(registration)
        listeners.append((registration, listener))
        return noErr
    }

    func removePropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        listener: @escaping AudioObjectPropertyListenerBlock
    ) -> OSStatus {
        let registration = Self.registration(objectID: objectID, address: address)
        removed.append(registration)
        listeners.removeAll { $0.0 == registration }
        return noErr
    }

    func fire(objectID: AudioObjectID, selector: AudioObjectPropertySelector) {
        let matches = listeners.filter { $0.0.objectID == objectID && $0.0.selector == selector }
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        for match in matches {
            withUnsafePointer(to: &address) { pointer in
                match.1(1, pointer)
            }
        }
    }

    var activeObjectIDs: Set<AudioObjectID> {
        Set(listeners.map(\.0.objectID))
    }

    private static func registration(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress
    ) -> Registration {
        Registration(
            objectID: objectID,
            selector: address.mSelector,
            scope: address.mScope,
            element: address.mElement
        )
    }
}

private final class FakeVolumeDevices: VolumeDeviceInspecting {
    var deviceID: AudioDeviceID? = 10
    var addressesByDevice: [AudioDeviceID: [AudioObjectPropertyAddress]] = [
        10: [
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
        ],
        20: [
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            )
        ]
    ]

    func defaultOutputDeviceID() -> AudioDeviceID? {
        deviceID
    }

    func listenAddresses(for deviceID: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        addressesByDevice[deviceID] ?? []
    }
}

private final class CountingDisplayProvider: OnlineDisplayProviding, @unchecked Sendable {
    var displays: [OnlineDisplay]
    var mainID: CGDirectDisplayID
    private(set) var onlineFetchCount = 0
    private(set) var mainFetchCount = 0

    init(displays: [OnlineDisplay], mainID: CGDirectDisplayID) {
        self.displays = displays
        self.mainID = mainID
    }

    func onlineDisplays() -> [OnlineDisplay] {
        onlineFetchCount += 1
        return displays
    }

    func mainDisplayID() -> CGDirectDisplayID {
        mainFetchCount += 1
        return mainID
    }
}

final class HUDEventDrivenTests: XCTestCase {
    func testDefaultFallbackPollIntervalIsSlow() {
        XCTAssertGreaterThanOrEqual(HUDModule.defaultFallbackPollInterval, 15)
        XCTAssertLessThanOrEqual(HUDModule.defaultFallbackPollInterval, 30)
        XCTAssertEqual(HUDModule().compactLiveActivityRank, 40)
    }

    func testVolumeMonitorEventUpdatesHUDWithoutPolling() {
        let volume = EventVolumeController()
        let brightness = EventBrightnessController()
        let volumeMonitor = FakeVolumeMonitor()
        let displayMonitor = FakeDisplayListMonitor()
        let module = HUDModule(
            volumeController: volume,
            brightnessController: brightness,
            pollInterval: 10_000,
            volumeMonitor: volumeMonitor,
            displayListMonitor: displayMonitor
        )
        module.start()
        waitForMain(0.25)
        XCTAssertEqual(module.volume.scalar, 0.5, accuracy: 0.001)
        XCTAssertEqual(volumeMonitor.startCount, 1)

        volume.snapshotValue = HUDVolumeSnapshot(scalar: 0.18, isMuted: true, canControl: true)
        waitForMain(0.2)
        XCTAssertEqual(module.volume.scalar, 0.5, accuracy: 0.001)

        volumeMonitor.fire()
        waitForMain(0.25)
        XCTAssertEqual(module.volume.scalar, 0.18, accuracy: 0.001)
        XCTAssertTrue(module.volume.isMuted)
        XCTAssertTrue(module.showsCompactLiveActivity)
        module.stop()
        XCTAssertEqual(volumeMonitor.stopCount, 1)
        XCTAssertEqual(displayMonitor.stopCount, 1)
    }

    func testDisplayListEventInvalidatesCacheAndRefreshesBrightness() {
        let volume = EventVolumeController()
        let brightness = EventBrightnessController()
        let volumeMonitor = FakeVolumeMonitor()
        let displayMonitor = FakeDisplayListMonitor()
        let module = HUDModule(
            volumeController: volume,
            brightnessController: brightness,
            pollInterval: 10_000,
            volumeMonitor: volumeMonitor,
            displayListMonitor: displayMonitor
        )
        module.start()
        waitForMain(0.25)
        XCTAssertEqual(module.brightness.scalar, 0.75, accuracy: 0.001)

        brightness.snapshotValue = HUDBrightnessSnapshot(scalar: 0.33, canControl: true)
        displayMonitor.fire()
        waitForMain(0.25)
        XCTAssertEqual(brightness.invalidateCount, 1)
        XCTAssertEqual(module.brightness.scalar, 0.33, accuracy: 0.001)
        module.stop()
    }

    func testFallbackPollUpdatesExternalBrightnessChanges() {
        let volume = EventVolumeController()
        let brightness = EventBrightnessController()
        let module = HUDModule(
            volumeController: volume,
            brightnessController: brightness,
            pollInterval: 0.12,
            volumeMonitor: FakeVolumeMonitor(),
            displayListMonitor: FakeDisplayListMonitor()
        )
        module.start()
        waitForMain(0.2)
        brightness.snapshotValue = HUDBrightnessSnapshot(scalar: 0.41, canControl: true)
        waitForMain(0.4)
        XCTAssertEqual(module.brightness.scalar, 0.41, accuracy: 0.001)
        module.stop()
    }

    func testFallbackPollPausesWhileLifecycleInactive() {
        let lifecycle = LifecycleObserver()
        let volume = EventVolumeController()
        let brightness = EventBrightnessController()
        let module = HUDModule(
            volumeController: volume,
            brightnessController: brightness,
            pollInterval: 0.1,
            volumeMonitor: FakeVolumeMonitor(),
            displayListMonitor: FakeDisplayListMonitor(),
            lifecycle: lifecycle
        )
        module.start()
        waitForMain(0.2)
        lifecycle.handle(.screensDidSleep)
        brightness.snapshotValue = HUDBrightnessSnapshot(scalar: 0.22, canControl: true)
        waitForMain(0.35)
        XCTAssertEqual(module.brightness.scalar, 0.75, accuracy: 0.001)

        lifecycle.handle(.screensDidWake)
        waitForMain(0.25)
        XCTAssertEqual(module.brightness.scalar, 0.22, accuracy: 0.001)
        module.stop()
    }

    func testStopIgnoresLaterMonitorEvents() {
        let volume = EventVolumeController()
        let brightness = EventBrightnessController()
        let volumeMonitor = FakeVolumeMonitor()
        let module = HUDModule(
            volumeController: volume,
            brightnessController: brightness,
            pollInterval: 10_000,
            volumeMonitor: volumeMonitor,
            displayListMonitor: FakeDisplayListMonitor()
        )
        module.start()
        waitForMain(0.2)
        module.stop()
        volume.snapshotValue = HUDVolumeSnapshot(scalar: 0.05, isMuted: false, canControl: true)
        volumeMonitor.fire()
        waitForMain(0.2)
        XCTAssertEqual(module.volume.scalar, 0.5, accuracy: 0.001)
    }

    private func waitForMain(_ interval: TimeInterval) {
        let done = expectation(description: "wait \(interval)")
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            done.fulfill()
        }
        wait(for: [done], timeout: interval + 1.5)
    }
}

final class SystemVolumeChangeMonitorTests: XCTestCase {
    func testStartAttachesDefaultDeviceVolumeAndMuteListeners() {
        let listener = FakeAudioPropertyListener()
        let devices = FakeVolumeDevices()
        let monitor = SystemVolumeChangeMonitor(listener: listener, devices: devices, queue: .main)
        var fires = 0
        monitor.start { fires += 1 }

        XCTAssertEqual(monitor.currentDeviceID, 10)
        XCTAssertTrue(listener.added.contains(where: {
            $0.objectID == AudioObjectID(kAudioObjectSystemObject)
                && $0.selector == kAudioHardwarePropertyDefaultOutputDevice
        }))
        XCTAssertTrue(listener.added.contains(where: {
            $0.objectID == 10 && $0.selector == kAudioDevicePropertyVolumeScalar
        }))
        XCTAssertTrue(listener.added.contains(where: {
            $0.objectID == 10 && $0.selector == kAudioDevicePropertyMute
        }))

        listener.fire(objectID: 10, selector: kAudioDevicePropertyVolumeScalar)
        XCTAssertEqual(fires, 1)
        monitor.stop()
    }

    func testDefaultDeviceSwitchMovesListenersToTheNewDevice() {
        let listener = FakeAudioPropertyListener()
        let devices = FakeVolumeDevices()
        let monitor = SystemVolumeChangeMonitor(listener: listener, devices: devices, queue: .main)
        var fires = 0
        monitor.start { fires += 1 }

        devices.deviceID = 20
        listener.fire(
            objectID: AudioObjectID(kAudioObjectSystemObject),
            selector: kAudioHardwarePropertyDefaultOutputDevice
        )

        XCTAssertEqual(monitor.currentDeviceID, 20)
        XCTAssertEqual(fires, 1)
        XCTAssertTrue(listener.removed.contains(where: {
            $0.objectID == 10 && $0.selector == kAudioDevicePropertyVolumeScalar
        }))
        XCTAssertTrue(listener.removed.contains(where: {
            $0.objectID == 10 && $0.selector == kAudioDevicePropertyMute
        }))
        XCTAssertTrue(listener.added.contains(where: {
            $0.objectID == 20 && $0.selector == kAudioDevicePropertyVolumeScalar && $0.element == 1
        }))
        XCTAssertFalse(listener.activeObjectIDs.contains(10))
        XCTAssertTrue(listener.activeObjectIDs.contains(20))

        listener.fire(objectID: 20, selector: kAudioDevicePropertyMute)
        XCTAssertEqual(fires, 2)
        monitor.stop()
    }

    func testStopRemovesAllListeners() {
        let listener = FakeAudioPropertyListener()
        let devices = FakeVolumeDevices()
        let monitor = SystemVolumeChangeMonitor(listener: listener, devices: devices, queue: .main)
        monitor.start {}
        monitor.stop()

        XCTAssertNil(monitor.currentDeviceID)
        XCTAssertTrue(listener.activeObjectIDs.isEmpty)
        XCTAssertTrue(listener.removed.contains(where: {
            $0.objectID == AudioObjectID(kAudioObjectSystemObject)
                && $0.selector == kAudioHardwarePropertyDefaultOutputDevice
        }))
        XCTAssertTrue(listener.removed.contains(where: { $0.objectID == 10 }))
    }

    func testRealMonitorStartStopDoesNotCrash() throws {
        let inspector = SystemVolumeDeviceInspector()
        guard inspector.defaultOutputDeviceID() != nil else {
            throw XCTSkip("No default output device on this host")
        }
        let monitor = SystemVolumeChangeMonitor()
        monitor.start {}
        monitor.stop()
        monitor.stop()
    }
}

final class DisplayCacheAndNotificationTests: XCTestCase {
    func testCachedDisplayProviderReusesListUntilInvalidated() {
        let inner = CountingDisplayProvider(
            displays: [
                OnlineDisplay(id: 11, isBuiltIn: false),
                OnlineDisplay(id: 22, isBuiltIn: true)
            ],
            mainID: 11
        )
        let cache = CachingOnlineDisplayProvider(inner: inner)
        let selector = PreferredBrightnessDisplaySelector(displays: cache)

        XCTAssertEqual(selector.preferredDisplayID(), 22)
        XCTAssertEqual(selector.preferredDisplayID(), 22)
        XCTAssertEqual(inner.onlineFetchCount, 1)
        XCTAssertEqual(cache.onlineDisplayFetchCount, 1)

        cache.invalidate()
        inner.displays = [OnlineDisplay(id: 33, isBuiltIn: false)]
        inner.mainID = 33
        XCTAssertEqual(selector.preferredDisplayID(), 33)
        XCTAssertEqual(inner.onlineFetchCount, 2)
        XCTAssertEqual(inner.mainFetchCount, 1)
    }

    func testScreenParametersNotificationInvokesHandler() {
        let center = NotificationCenter()
        let monitor = ScreenParametersDisplayMonitor(center: center)
        var fires = 0
        monitor.start { fires += 1 }
        center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let done = expectation(description: "notification delivered")
        DispatchQueue.main.async {
            XCTAssertEqual(fires, 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        monitor.stop()
        center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let stopped = expectation(description: "stopped monitor ignores notification")
        DispatchQueue.main.async {
            XCTAssertEqual(fires, 1)
            stopped.fulfill()
        }
        wait(for: [stopped], timeout: 2)
    }

    func testDisplayBrightnessControllerInvalidatesInjectedCache() {
        let inner = CountingDisplayProvider(
            displays: [OnlineDisplay(id: 22, isBuiltIn: true)],
            mainID: 22
        )
        let cache = CachingOnlineDisplayProvider(inner: inner)
        _ = cache.onlineDisplays()
        XCTAssertEqual(inner.onlineFetchCount, 1)
        let controller = DisplayBrightnessController(
            displayServices: DisplayServicesBrightnessBackend(
                selector: PreferredBrightnessDisplaySelector(displays: cache)
            ),
            ioDisplayConnect: IODisplayConnectBrightnessBackend(),
            displayCache: cache
        )
        controller.invalidateDisplayCache()
        _ = cache.onlineDisplays()
        XCTAssertEqual(inner.onlineFetchCount, 2)
    }
}
