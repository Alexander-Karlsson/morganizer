import AppKit
import Foundation

protocol DisplayListChangeMonitoring: AnyObject {
    func start(handler: @escaping () -> Void)
    func stop()
}

/// Refreshes brightness when the online display list changes.
final class ScreenParametersDisplayMonitor: DisplayListChangeMonitoring {
    private let center: NotificationCenter
    private var observer: NSObjectProtocol?

    init(center: NotificationCenter = .default) {
        self.center = center
    }

    deinit {
        stop()
    }

    func start(handler: @escaping () -> Void) {
        stop()
        observer = center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            handler()
        }
    }

    func stop() {
        if let observer {
            center.removeObserver(observer)
        }
        observer = nil
    }
}
