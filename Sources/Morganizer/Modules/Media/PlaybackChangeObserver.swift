import Foundation

protocol PlaybackChangeObserving: AnyObject {
    func start(handler: @escaping () -> Void)
    func stop()
}

/// Distributed playback notifications posted by system music players.
enum PlaybackNotification {
    /// Public notification names observed on this macOS version.
    static let musicPlayerInfo = Notification.Name("com.apple.Music.playerInfo")
    /// Compatibility name still posted alongside `musicPlayerInfo`.
    static let legacyMusicPlayerInfo = Notification.Name("com.apple.iTunes.playerInfo")
    static let streamingPlaybackStateChanged = Notification.Name(
        "com.spotify.client.PlaybackStateChanged"
    )

    static let observedNames: [Notification.Name] = [
        musicPlayerInfo,
        legacyMusicPlayerInfo,
        streamingPlaybackStateChanged
    ]

    /// Payload keys verified from live `com.apple.Music.playerInfo` delivery.
    /// Stopped events may include only `playerState`.
    static let playerStateKey = "Player State"
    static let nameKey = "Name"
    static let artistKey = "Artist"
    static let albumKey = "Album"
    static let totalTimeKey = "Total Time"
    static let persistentIDKey = "PersistentID"
    static let libraryPersistentIDKey = "Library PersistentID"
}

/// Refreshes now-playing state when a player posts a playback or track change.
final class DistributedPlaybackChangeObserver: PlaybackChangeObserving {
    private let center: DistributedNotificationCenter
    private var observers: [NSObjectProtocol] = []

    init(center: DistributedNotificationCenter = .default()) {
        self.center = center
    }

    deinit {
        stop()
    }

    func start(handler: @escaping () -> Void) {
        stop()
        observers = PlaybackNotification.observedNames.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                handler()
            }
        }
    }

    func stop() {
        for observer in observers {
            center.removeObserver(observer)
        }
        observers = []
    }
}
