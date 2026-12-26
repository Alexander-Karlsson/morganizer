import AppKit
import ApplicationServices
import Foundation

public protocol WindowUndoSystemBridging: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    func openAccessibilitySettings()
    func startMonitoring(onEvent: @escaping (WindowUndoCapture) -> Void)
    func stopMonitoring()
    func reopen(_ entry: ClosedWindowEntry) -> Bool
}

public protocol WindowUndoTrustChecking: AnyObject {
    var isTrusted: Bool { get }
}

public final class SystemWindowUndoTrust: WindowUndoTrustChecking {
    public init() {}

    public var isTrusted: Bool {
        AXIsProcessTrusted()
    }
}

/// Live workspace + Accessibility bridge. Safe to construct without permission.
public final class SystemWindowUndoBridge: WindowUndoSystemBridging {
    public static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    private let workspace: NSWorkspace
    private let ownBundleIdentifier: String
    private let trust: WindowUndoTrustChecking
    private let trustPollInterval: TimeInterval
    private var onEvent: ((WindowUndoCapture) -> Void)?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var activationObserver: NSObjectProtocol?
    private let accessibilityMonitor = WindowUndoAccessibilityMonitor()
    private var trustPollTimer: RepeatingTimer?
    private var lastTrusted = false
    private var isMonitoring = false

    public init(
        workspace: NSWorkspace = .shared,
        ownBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "se.golife.morganizer",
        trust: WindowUndoTrustChecking = SystemWindowUndoTrust(),
        trustPollInterval: TimeInterval = 2.0
    ) {
        self.workspace = workspace
        self.ownBundleIdentifier = ownBundleIdentifier
        self.trust = trust
        self.trustPollInterval = trustPollInterval
    }

    public var isAccessibilityTrusted: Bool {
        trust.isTrusted
    }

    var isAccessibilityTrustPolling: Bool {
        trustPollTimer?.isValid == true
    }

    public func openAccessibilitySettings() {
        workspace.open(Self.accessibilitySettingsURL)
    }

    public func startMonitoring(onEvent: @escaping (WindowUndoCapture) -> Void) {
        stopMonitoring()
        self.onEvent = onEvent
        isMonitoring = true
        lastTrusted = isAccessibilityTrusted
        observeWorkspace()
        observeActivation()
        syncAccessibilityMonitor()
        syncTrustPoll()
    }

    public func stopMonitoring() {
        isMonitoring = false
        stopTrustPoll()
        stopObservingActivation()
        for observer in workspaceObservers {
            workspace.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        accessibilityMonitor.stop()
        onEvent = nil
    }

    public func reopen(_ entry: ClosedWindowEntry) -> Bool {
        if let documentURL = entry.documentURL {
            return openDocument(documentURL, bundleIdentifier: entry.bundleIdentifier)
        }
        return activateOrLaunch(bundleIdentifier: entry.bundleIdentifier, sendReopenShortcut: true)
    }

    private func observeWorkspace() {
        let center = workspace.notificationCenter
        let launched = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: workspace,
            queue: .main
        ) { [weak self] notification in
            self?.handleLaunch(notification)
        }
        let terminated = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: workspace,
            queue: .main
        ) { [weak self] notification in
            self?.handleTermination(notification)
        }
        workspaceObservers = [launched, terminated]
    }

    private func handleLaunch(_ notification: Notification) {
        guard isAccessibilityTrusted else {
            handlePermissionFailure()
            return
        }
        guard let app = runningApplication(from: notification), shouldTrack(app) else { return }
        accessibilityMonitor.attach(to: app)
    }

    private func handleTermination(_ notification: Notification) {
        guard let app = runningApplication(from: notification), shouldTrack(app) else { return }
        accessibilityMonitor.detach(pid: app.processIdentifier)
        emit(
            WindowUndoCapture(
                appName: app.localizedName ?? app.bundleIdentifier ?? "Unknown",
                bundleIdentifier: app.bundleIdentifier ?? "",
                windowTitle: "",
                documentPath: nil,
                processIdentifier: app.processIdentifier,
                kind: .application
            )
        )
    }

    private func runningApplication(from notification: Notification) -> NSRunningApplication? {
        notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }

    private func shouldTrack(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular else { return false }
        guard let bundle = app.bundleIdentifier, !bundle.isEmpty else { return false }
        return bundle != ownBundleIdentifier
    }

    private func syncAccessibilityMonitor() {
        if isAccessibilityTrusted {
            accessibilityMonitor.start { [weak self] capture in
                self?.emit(capture)
            }
            for app in workspace.runningApplications where shouldTrack(app) {
                accessibilityMonitor.attach(to: app)
            }
        } else {
            accessibilityMonitor.stop()
        }
    }

    private func observeActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.recheckTrust()
        }
    }

    private func stopObservingActivation() {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    private func handlePermissionFailure() {
        recheckTrust()
    }

    private func recheckTrust() {
        pollTrust()
        syncTrustPoll()
    }

    private func syncTrustPoll() {
        if isMonitoring && !isAccessibilityTrusted {
            startTrustPoll()
        } else {
            stopTrustPoll()
        }
    }

    private func startTrustPoll() {
        guard trustPollTimer == nil else { return }
        trustPollTimer = RepeatingTimer.schedule(interval: trustPollInterval) { [weak self] in
            self?.pollTrust()
            self?.syncTrustPoll()
        }
    }

    private func stopTrustPoll() {
        trustPollTimer?.invalidate()
        trustPollTimer = nil
    }

    private func pollTrust() {
        let trusted = isAccessibilityTrusted
        guard trusted != lastTrusted else { return }
        lastTrusted = trusted
        syncAccessibilityMonitor()
    }

    private func emit(_ capture: WindowUndoCapture) {
        onEvent?(capture)
    }

    private func openDocument(_ url: URL, bundleIdentifier: String) -> Bool {
        if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            workspace.open([url], withApplicationAt: appURL, configuration: configuration)
            return true
        }
        return workspace.open(url)
    }

    private func activateOrLaunch(bundleIdentifier: String, sendReopenShortcut: Bool) -> Bool {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            running.activate()
            if sendReopenShortcut {
                if isAccessibilityTrusted {
                    WindowUndoKeyEvents.postCommandShiftT(to: running.processIdentifier)
                } else {
                    handlePermissionFailure()
                }
            }
            return true
        }
        guard let appURL = workspace.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        workspace.openApplication(at: appURL, configuration: configuration)
        return true
    }
}

enum WindowUndoKeyEvents {
    static func postCommandShiftT(to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCodeT: CGKeyCode = 0x11
        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeT, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeT, keyDown: false)
        else {
            return
        }
        let flags: CGEventFlags = [.maskCommand, .maskShift]
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.postToPid(pid)
        keyUp.postToPid(pid)
    }
}
