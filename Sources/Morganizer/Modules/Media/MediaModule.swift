import AppKit
import Combine
import Foundation
import SwiftUI

public final class MediaModule: MorganizerModule {
    public let id = "media"
    public let title = "Media"
    public let systemImage = "music.note"
    @Published public var isEnabled = true
    public var runsOutsideExpandedIsland: Bool { true }
    public var showsCompactLiveActivity: Bool { nowPlaying.isPlaying }
    public var compactLiveActivityRank: Int { 20 }

    public static let defaultFallbackPollInterval: TimeInterval = 20

    @Published private(set) var nowPlaying = NowPlayingSnapshot.idle
    @Published private(set) var artwork: NSImage?
    @Published private(set) var outputDevices: [AudioOutputDevice] = []

    private let probe: NowPlayingProbe
    private let audioCatalog: any AudioOutputCataloging
    private let playbackObserver: any PlaybackChangeObserving
    private let deviceListMonitor: any AudioOutputDeviceListMonitoring
    private let lifecycle: LifecycleObserver
    private var pollTimer: RepeatingTimer?
    private let pollInterval: TimeInterval
    private(set) var currentPollInterval: TimeInterval
    private let workQueue = DispatchQueue(label: "se.golife.morganizer.media.work", qos: .utility)
    private let refreshLock = NSLock()
    private var refreshInFlight = false
    private var refreshQueued = false
    private var deviceRefreshInFlight = false
    private var deviceRefreshQueued = false
    private var previousProbe = NowPlayingSnapshot.idle // Accessed only on workQueue.
    private let artworkLoader = ArtworkLoader()
    private var artworkTask: Task<Void, Never>?
    private var stopped = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private(set) var expandedMediaVisible = false

    public init(
        probe: NowPlayingProbe = NowPlayingProbe(),
        audioCatalog: any AudioOutputCataloging = AudioOutputCatalog(),
        pollInterval: TimeInterval = MediaModule.defaultFallbackPollInterval
    ) {
        self.probe = probe
        self.audioCatalog = audioCatalog
        self.pollInterval = pollInterval
        self.currentPollInterval = pollInterval
        self.playbackObserver = DistributedPlaybackChangeObserver()
        self.deviceListMonitor = CoreAudioOutputDeviceListMonitor()
        self.lifecycle = .shared
    }

    init(
        probe: NowPlayingProbe,
        audioCatalog: any AudioOutputCataloging,
        pollInterval: TimeInterval,
        playbackObserver: any PlaybackChangeObserving,
        deviceListMonitor: any AudioOutputDeviceListMonitoring,
        lifecycle: LifecycleObserver = .shared
    ) {
        self.probe = probe
        self.audioCatalog = audioCatalog
        self.pollInterval = pollInterval
        self.currentPollInterval = pollInterval
        self.playbackObserver = playbackObserver
        self.deviceListMonitor = deviceListMonitor
        self.lifecycle = lifecycle
    }

    public func start() {
        guard pollTimer == nil else { return }
        stopped = false
        observeWorkspace()
        playbackObserver.start { [weak self] in
            self?.refresh()
        }
        deviceListMonitor.start { [weak self] in
            self?.refreshOutputDevices()
        }
        pollTimer = RepeatingTimer.schedule(interval: pollInterval, lifecycle: lifecycle) { [weak self] in
            self?.refresh()
        }
        currentPollInterval = pollInterval
        refresh()
        if expandedMediaVisible {
            refreshOutputDevices()
        }
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        playbackObserver.stop()
        deviceListMonitor.stop()
        removeWorkspaceObservers()
        stopped = true
        expandedMediaVisible = false
        artworkTask?.cancel()
        artworkTask = nil
        artwork = nil
        refreshLock.lock()
        refreshInFlight = false
        refreshQueued = false
        deviceRefreshInFlight = false
        deviceRefreshQueued = false
        refreshLock.unlock()
    }

    public func compactContent() -> some View {
        MediaCompactView(module: self)
    }

    public func compactLiveLeading() -> some View {
        MediaCompactLiveLeading(module: self)
    }

    public func compactLiveTrailing() -> some View {
        MediaCompactLiveTrailing(module: self)
    }

    public func expandedContent() -> some View {
        MediaExpandedView(module: self)
    }

    public func settingsContent() -> some View {
        MediaSettingsView(pollInterval: pollInterval)
    }

    func setExpandedMediaVisible(_ visible: Bool) {
        guard expandedMediaVisible != visible else { return }
        expandedMediaVisible = visible
        if visible {
            refreshOutputDevices()
        }
    }

    func refresh() {
        refreshLock.lock()
        guard !refreshInFlight else {
            refreshQueued = true
            refreshLock.unlock()
            return
        }
        refreshInFlight = true
        refreshLock.unlock()

        workQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.probe.currentSnapshot(reusing: self.previousProbe)
            self.previousProbe = snapshot
            DispatchQueue.main.async {
                if !self.stopped {
                    self.updatePlayback(snapshot)
                }
                self.refreshLock.lock()
                self.refreshInFlight = false
                let again = self.refreshQueued
                self.refreshQueued = false
                self.refreshLock.unlock()
                if again, !self.stopped {
                    self.refresh()
                }
            }
        }
    }

    func refreshOutputDevices() {
        refreshLock.lock()
        guard !deviceRefreshInFlight else {
            deviceRefreshQueued = true
            refreshLock.unlock()
            return
        }
        deviceRefreshInFlight = true
        refreshLock.unlock()

        workQueue.async { [weak self] in
            guard let self else { return }
            let devices = self.audioCatalog.listDevices()
            DispatchQueue.main.async {
                if !self.stopped, self.outputDevices != devices {
                    self.outputDevices = devices
                }
                self.refreshLock.lock()
                self.deviceRefreshInFlight = false
                let again = self.deviceRefreshQueued
                self.deviceRefreshQueued = false
                self.refreshLock.unlock()
                if again, !self.stopped {
                    self.refreshOutputDevices()
                }
            }
        }
    }

    private func observeWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let refreshOnChange: (Notification) -> Void = { [weak self] _ in
            self?.refresh()
        }
        workspaceObservers = [
            center.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main,
                using: refreshOnChange
            ),
            center.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main,
                using: refreshOnChange
            )
        ]
    }

    private func removeWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers = []
    }

    @MainActor
    func updatePlayback(_ snapshot: NowPlayingSnapshot) {
        let previous = nowPlaying
        if previous != snapshot { nowPlaying = snapshot }
        if artworkTask != nil, !snapshot.isIdle, previous.artworkURL == snapshot.artworkURL,
           previous.artworkData == snapshot.artworkData { return }
        artworkTask?.cancel()
        artworkTask = nil
        if artwork != nil { artwork = nil }
        guard !snapshot.isIdle, snapshot.artworkURL != nil || snapshot.artworkData != nil else { return }
        artworkTask = Task { [weak self, artworkLoader] in
            guard let image = await artworkLoader.image(for: snapshot), !Task.isCancelled else { return }
            self?.artwork = NSImage(cgImage: image, size: .zero)
        }
    }

    func togglePlayPause() {
        let snapshot = nowPlaying
        guard !snapshot.isIdle else { return }
        workQueue.async { [weak self] in
            self?.probe.togglePlayPause(snapshot: snapshot)
            self?.refresh()
        }
    }

    func skipForward() {
        let snapshot = nowPlaying
        guard !snapshot.isIdle else { return }
        workQueue.async { [weak self] in
            self?.probe.nextTrack(snapshot: snapshot)
            self?.refresh()
        }
    }

    func skipBackward() {
        let snapshot = nowPlaying
        guard !snapshot.isIdle else { return }
        workQueue.async { [weak self] in
            self?.probe.previousTrack(snapshot: snapshot)
            self?.refresh()
        }
    }

    func selectOutputDevice(id: UInt32) {
        workQueue.async { [weak self] in
            guard let self, self.audioCatalog.setDefaultOutput(deviceID: id) else { return }
            self.refreshOutputDevices()
        }
    }
}
