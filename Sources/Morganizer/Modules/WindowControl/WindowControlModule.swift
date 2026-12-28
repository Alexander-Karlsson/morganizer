import AppKit
import Combine
import Foundation
import SwiftUI

public final class WindowControlModule: MorganizerModule {
    public let id = "window-control"
    public let title = "Windows"
    public let systemImage = "macwindow.on.rectangle"
    @Published public var isEnabled = true
    public var runsOutsideExpandedIsland: Bool { true }

    @Published private(set) var isAccessibilityTrusted = false
    @Published private(set) var shortcuts = WindowControlShortcutSet.defaults
    @Published private(set) var registrationFailures: Set<WindowControlAction> = []

    private let system: WindowControlSystemBridging
    private let hotkey: WindowControlHotkeyRegistering
    private let store: WindowControlShortcutStore
    private var isRunning = false
    private var isRecordingShortcut = false
    private var trustPollTimer: RepeatingTimer?
    private var activationObserver: NSObjectProtocol?
    private let trustPollInterval: TimeInterval

    public init(
        system: WindowControlSystemBridging = SystemWindowControlBridge(),
        hotkey: WindowControlHotkeyRegistering = WindowControlCarbonHotkey(),
        defaults: UserDefaults = .standard,
        trustPollInterval: TimeInterval = 2.0
    ) {
        self.system = system
        self.hotkey = hotkey
        store = WindowControlShortcutStore(defaults: defaults)
        shortcuts = store.load()
        self.trustPollInterval = trustPollInterval
        hotkey.onAction = { [weak self] action in
            self?.perform(action)
        }
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        observeActivation()
        refreshAccessibilityStatus()
        registerHotkeysIfNeeded()
        syncTrustPoll()
    }

    public func stop() {
        isRunning = false
        isRecordingShortcut = false
        hotkey.unregister()
        registrationFailures = []
        stopObservingActivation()
        stopTrustPoll()
    }

    var isAccessibilityTrustPolling: Bool {
        trustPollTimer?.isValid == true
    }

    public func compactContent() -> some View {
        WindowControlCompactView(module: self)
    }

    public func expandedContent() -> some View {
        WindowControlExpandedView(module: self)
    }

    public func settingsContent() -> some View {
        WindowControlSettingsView(module: self)
    }

    func refreshAccessibilityStatus() {
        let trusted = system.isAccessibilityTrusted
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
        }
        syncTrustPoll()
    }

    func openAccessibilitySettings() {
        system.openAccessibilitySettings()
        refreshAccessibilityStatus()
    }

    func shortcut(for action: WindowControlAction) -> KeyboardShortcut {
        shortcuts[action]
    }

    func registrationFailureMessage(for action: WindowControlAction) -> String? {
        guard registrationFailures.contains(action) else { return nil }
        return "Could not register this shortcut. It may already be in use."
    }

    func beginShortcutRecording() {
        isRecordingShortcut = true
        if isRunning {
            hotkey.unregister()
        }
    }

    func endShortcutRecording() {
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        registerHotkeysIfNeeded()
    }

    @discardableResult
    func applyShortcut(_ shortcut: KeyboardShortcut, for action: WindowControlAction) -> String? {
        if let message = WindowControlShortcutConflict.message(
            for: shortcut,
            assigning: action,
            in: shortcuts
        ) {
            return message
        }
        if shortcuts[action] == shortcut {
            return nil
        }

        var next = shortcuts
        next[action] = shortcut

        if isRunning && !isRecordingShortcut {
            let failures = hotkey.register(next)
            if failures.contains(action) {
                registrationFailures = hotkey.register(shortcuts)
                return "Could not register this shortcut. It may already be in use."
            }
            registrationFailures = failures
        }

        shortcuts = next
        store.save(next)
        return nil
    }

    func resetShortcutsToDefaults() {
        let next = WindowControlShortcutSet.defaults
        shortcuts = next
        store.reset()
        if isRunning && !isRecordingShortcut {
            registrationFailures = hotkey.register(next)
        }
    }

    func perform(_ action: WindowControlAction) {
        refreshAccessibilityStatus()
        guard isRunning, isAccessibilityTrusted else {
            syncTrustPoll()
            return
        }
        guard let axFrame = system.focusedWindowFrameAX() else {
            if !system.isAccessibilityTrusted {
                refreshAccessibilityStatus()
            }
            return
        }
        let layout = system.currentLayout()
        let appKitFrame = WindowControlGeometry.appKitFrame(
            fromAX: axFrame,
            primaryMaxY: layout.primaryMaxY
        )
        guard let nextAppKit = nextFrame(for: action, windowFrame: appKitFrame, layout: layout) else {
            return
        }
        let nextAX = WindowControlGeometry.axFrame(
            fromAppKit: nextAppKit,
            primaryMaxY: layout.primaryMaxY
        )
        _ = system.setFocusedWindowFrameAX(nextAX)
    }

    private func nextFrame(
        for action: WindowControlAction,
        windowFrame: CGRect,
        layout: WindowControlScreenLayout
    ) -> CGRect? {
        switch action {
        case .moveToNextDisplay:
            return WindowControlGeometry.frameMovedToNextDisplay(
                windowFrame: windowFrame,
                screens: layout.screens
            )
        case .forceSixteenNine:
            guard let visible = WindowControlGeometry.visibleFrame(
                for: windowFrame,
                screens: layout.screens
            ) else { return nil }
            return WindowControlGeometry.sixteenNineFrame(
                windowFrame: windowFrame,
                visibleFrame: visible
            )
        case .center:
            guard let visible = WindowControlGeometry.visibleFrame(
                for: windowFrame,
                screens: layout.screens
            ) else { return nil }
            return WindowControlGeometry.centeredFrame(
                windowFrame: windowFrame,
                visibleFrame: visible
            )
        case .snapLeftHalf:
            guard let visible = WindowControlGeometry.visibleFrame(
                for: windowFrame,
                screens: layout.screens
            ) else { return nil }
            return WindowControlGeometry.leftHalfFrame(visibleFrame: visible)
        case .snapRightHalf:
            guard let visible = WindowControlGeometry.visibleFrame(
                for: windowFrame,
                screens: layout.screens
            ) else { return nil }
            return WindowControlGeometry.rightHalfFrame(visibleFrame: visible)
        case .fillVisibleFrame:
            guard let visible = WindowControlGeometry.visibleFrame(
                for: windowFrame,
                screens: layout.screens
            ) else { return nil }
            return WindowControlGeometry.fillVisibleFrame(visible)
        }
    }

    private func registerHotkeysIfNeeded() {
        guard isRunning, !isRecordingShortcut else { return }
        registrationFailures = hotkey.register(shortcuts)
    }

    private func observeActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAccessibilityStatus()
        }
    }

    private func stopObservingActivation() {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    private func syncTrustPoll() {
        if isRunning && !system.isAccessibilityTrusted {
            startTrustPoll()
        } else {
            stopTrustPoll()
        }
    }

    private func startTrustPoll() {
        guard trustPollTimer == nil else { return }
        trustPollTimer = RepeatingTimer.schedule(interval: trustPollInterval) { [weak self] in
            self?.refreshAccessibilityStatus()
        }
    }

    private func stopTrustPoll() {
        trustPollTimer?.invalidate()
        trustPollTimer = nil
    }
}
