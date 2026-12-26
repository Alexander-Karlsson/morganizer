import CoreAudio
import XCTest
@testable import MorganizerLib

private final class EventScriptRunner: AppleScriptRunning, @unchecked Sendable {
    var responses: [String: String] = [:]
    private(set) var runCount = 0

    func run(source: String) -> String? {
        runCount += 1
        for (key, value) in responses where source.contains(key) {
            return value
        }
        return "idle"
    }
}

private final class EventPlaybackAppRunning: PlaybackAppRunning, @unchecked Sendable {
    var runningClients: Set<PlaybackClient> = [.music]

    func isRunning(client: PlaybackClient) -> Bool {
        runningClients.contains(client)
    }
}

private final class FakePlaybackObserver: PlaybackChangeObserving {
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

private final class FakeDeviceListMonitor: AudioOutputDeviceListMonitoring {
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

private final class CountingAudioCatalog: AudioOutputCataloging, @unchecked Sendable {
    var devices: [AudioOutputDevice] = [
        AudioOutputDevice(id: 1, name: "Built-in", isDefault: true)
    ]
    private(set) var listCount = 0
    private(set) var setDefaultCount = 0

    func listDevices() -> [AudioOutputDevice] {
        listCount += 1
        return devices
    }

    func setDefaultOutput(deviceID: UInt32) -> Bool {
        setDefaultCount += 1
        devices = devices.map {
            AudioOutputDevice(id: $0.id, name: $0.name, isDefault: $0.id == deviceID)
        }
        return true
    }
}

private final class FakeHardwareListener: AudioHardwarePropertyListening {
    struct Registration: Equatable {
        var objectID: AudioObjectID
        var selector: AudioObjectPropertySelector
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
        let registration = Registration(objectID: objectID, selector: address.mSelector)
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
        let registration = Registration(objectID: objectID, selector: address.mSelector)
        removed.append(registration)
        listeners.removeAll { $0.0 == registration }
        return noErr
    }

    func fire(selector: AudioObjectPropertySelector) {
        let matches = listeners.filter { $0.0.selector == selector }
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
}

final class MediaEventDrivenTests: XCTestCase {
    func testVerifiedNotificationNamesAndPayloadKeys() {
        XCTAssertEqual(PlaybackNotification.musicPlayerInfo.rawValue, "com.apple.Music.playerInfo")
        XCTAssertEqual(PlaybackNotification.legacyMusicPlayerInfo.rawValue, "com.apple.iTunes.playerInfo")
        XCTAssertEqual(
            PlaybackNotification.streamingPlaybackStateChanged.rawValue,
            "com.spotify.client.PlaybackStateChanged"
        )
        XCTAssertEqual(PlaybackNotification.playerStateKey, "Player State")
        XCTAssertEqual(PlaybackNotification.nameKey, "Name")
        XCTAssertEqual(PlaybackNotification.artistKey, "Artist")
        XCTAssertEqual(PlaybackNotification.albumKey, "Album")
        XCTAssertEqual(
            Set(PlaybackNotification.observedNames.map(\.rawValue)),
            [
                "com.apple.Music.playerInfo",
                "com.apple.iTunes.playerInfo",
                "com.spotify.client.PlaybackStateChanged"
            ]
        )
    }

    func testDistributedObserverDeliversPostedPlaybackNotification() {
        let observer = DistributedPlaybackChangeObserver()
        let delivered = expectation(description: "playback notification")
        delivered.expectedFulfillmentCount = 2
        observer.start {
            delivered.fulfill()
        }
        let center = DistributedNotificationCenter.default()
        center.postNotificationName(
            PlaybackNotification.musicPlayerInfo,
            object: nil,
            userInfo: [
                PlaybackNotification.playerStateKey: "Playing",
                PlaybackNotification.nameKey: "Song",
                PlaybackNotification.artistKey: "Artist",
                PlaybackNotification.albumKey: "Album"
            ],
            deliverImmediately: true
        )
        center.postNotificationName(
            PlaybackNotification.streamingPlaybackStateChanged,
            object: nil,
            userInfo: [PlaybackNotification.playerStateKey: "Paused"],
            deliverImmediately: true
        )
        wait(for: [delivered], timeout: 2)
        observer.stop()
    }

    func testPlaybackNotificationRefreshesWithoutWaitingForFallbackPoll() {
        let runner = EventScriptRunner()
        runner.responses["Music"] = "First\tA\tL\tpaused"
        let observer = FakePlaybackObserver()
        let catalog = CountingAudioCatalog()
        let module = MediaModule(
            probe: NowPlayingProbe(runner: runner, appRunning: EventPlaybackAppRunning()),
            audioCatalog: catalog,
            pollInterval: 10_000,
            playbackObserver: observer,
            deviceListMonitor: FakeDeviceListMonitor()
        )
        module.start()
        XCTAssertEqual(observer.startCount, 1)

        let initial = expectation(description: "initial snapshot")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(module.nowPlaying.title, "First")
            XCTAssertFalse(module.nowPlaying.isPlaying)
            initial.fulfill()
        }
        wait(for: [initial], timeout: 2)

        runner.responses["Music"] = "Second\tB\tM\tplaying"
        observer.fire()
        let updated = expectation(description: "notification refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(module.nowPlaying.title, "Second")
            XCTAssertTrue(module.nowPlaying.isPlaying)
            module.stop()
            XCTAssertEqual(observer.stopCount, 1)
            updated.fulfill()
        }
        wait(for: [updated], timeout: 2)
    }

    func testTrackChangeNotificationRefreshesMetadata() {
        let runner = EventScriptRunner()
        runner.responses["Music"] = "Alpha\tA\tOne\tplaying"
        let observer = FakePlaybackObserver()
        let module = MediaModule(
            probe: NowPlayingProbe(runner: runner, appRunning: EventPlaybackAppRunning()),
            audioCatalog: CountingAudioCatalog(),
            pollInterval: 10_000,
            playbackObserver: observer,
            deviceListMonitor: FakeDeviceListMonitor()
        )
        module.start()
        let first = expectation(description: "first track")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(module.nowPlaying.title, "Alpha")
            first.fulfill()
        }
        wait(for: [first], timeout: 2)

        runner.responses["Music"] = "Beta\tB\tTwo\tplaying"
        observer.fire()
        let second = expectation(description: "track change")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(module.nowPlaying.title, "Beta")
            XCTAssertEqual(module.nowPlaying.artist, "B")
            XCTAssertEqual(module.nowPlaying.album, "Two")
            module.stop()
            second.fulfill()
        }
        wait(for: [second], timeout: 2)
    }

    func testCollapsedRefreshDoesNotListAudioDevices() {
        let catalog = CountingAudioCatalog()
        let monitor = FakeDeviceListMonitor()
        let module = MediaModule(
            probe: NowPlayingProbe(runner: EventScriptRunner(), appRunning: EventPlaybackAppRunning()),
            audioCatalog: catalog,
            pollInterval: 10_000,
            playbackObserver: FakePlaybackObserver(),
            deviceListMonitor: monitor
        )
        module.start()
        module.refresh()
        let collapsed = expectation(description: "collapsed catalog idle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            XCTAssertFalse(module.expandedMediaVisible)
            XCTAssertEqual(catalog.listCount, 0)
            XCTAssertTrue(module.outputDevices.isEmpty)
            XCTAssertEqual(monitor.startCount, 1)
            collapsed.fulfill()
        }
        wait(for: [collapsed], timeout: 2)
        module.stop()
    }

    func testExpandedMediaViewListsAudioDevices() {
        let catalog = CountingAudioCatalog()
        let module = MediaModule(
            probe: NowPlayingProbe(runner: EventScriptRunner(), appRunning: EventPlaybackAppRunning()),
            audioCatalog: catalog,
            pollInterval: 10_000,
            playbackObserver: FakePlaybackObserver(),
            deviceListMonitor: FakeDeviceListMonitor()
        )
        module.start()
        module.setExpandedMediaVisible(true)
        let expanded = expectation(description: "expanded catalog")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            XCTAssertTrue(module.expandedMediaVisible)
            XCTAssertGreaterThanOrEqual(catalog.listCount, 1)
            XCTAssertEqual(module.outputDevices.map(\.name), ["Built-in"])
            module.setExpandedMediaVisible(false)
            let listed = catalog.listCount
            module.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                XCTAssertEqual(catalog.listCount, listed)
                module.stop()
                expanded.fulfill()
            }
        }
        wait(for: [expanded], timeout: 3)
    }

    func testDeviceListChangeQueriesCatalogWhileCollapsed() {
        let catalog = CountingAudioCatalog()
        let monitor = FakeDeviceListMonitor()
        let module = MediaModule(
            probe: NowPlayingProbe(runner: EventScriptRunner(), appRunning: EventPlaybackAppRunning()),
            audioCatalog: catalog,
            pollInterval: 10_000,
            playbackObserver: FakePlaybackObserver(),
            deviceListMonitor: monitor
        )
        module.start()
        let ready = expectation(description: "started collapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(catalog.listCount, 0)
            catalog.devices = [
                AudioOutputDevice(id: 1, name: "Built-in", isDefault: false),
                AudioOutputDevice(id: 2, name: "USB", isDefault: true)
            ]
            monitor.fire()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                XCTAssertEqual(catalog.listCount, 1)
                XCTAssertEqual(module.outputDevices.map(\.name), ["Built-in", "USB"])
                module.stop()
                XCTAssertEqual(monitor.stopCount, 1)
                ready.fulfill()
            }
        }
        wait(for: [ready], timeout: 3)
    }

    func testCoreAudioMonitorRegistersDeviceListAndDefaultOutput() {
        let listener = FakeHardwareListener()
        let monitor = CoreAudioOutputDeviceListMonitor(listener: listener, queue: .main)
        var fires = 0
        monitor.start { fires += 1 }
        XCTAssertEqual(
            Set(listener.added.map(\.selector)),
            [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
        )
        listener.fire(selector: kAudioHardwarePropertyDevices)
        listener.fire(selector: kAudioHardwarePropertyDefaultOutputDevice)
        XCTAssertEqual(fires, 2)
        monitor.stop()
        XCTAssertEqual(listener.removed.count, 2)
        listener.fire(selector: kAudioHardwarePropertyDevices)
        XCTAssertEqual(fires, 2)
    }
}
