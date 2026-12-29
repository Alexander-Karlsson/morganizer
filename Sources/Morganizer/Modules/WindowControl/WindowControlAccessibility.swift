import AppKit
import ApplicationServices
import Foundation

public struct WindowControlScreenLayout: Equatable, Sendable {
    public var screens: [WindowControlScreen]
    public var primaryMaxY: CGFloat

    public init(screens: [WindowControlScreen], primaryMaxY: CGFloat) {
        self.screens = screens
        self.primaryMaxY = primaryMaxY
    }

    public static func current(screens: [NSScreen] = NSScreen.screens) -> WindowControlScreenLayout {
        let mapped = screens.map {
            WindowControlScreen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let primaryMaxY = screens.first?.frame.maxY ?? 0
        return WindowControlScreenLayout(screens: mapped, primaryMaxY: primaryMaxY)
    }
}

public protocol WindowControlSystemBridging: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    func openAccessibilitySettings()
    func currentLayout() -> WindowControlScreenLayout
    /// Focused window frame in Accessibility coordinates (top-left origin of the primary display).
    func focusedWindowFrameAX() -> CGRect?
    func setFocusedWindowFrameAX(_ frame: CGRect) -> Bool
    func focusedWindowToken() -> String?
    func focusedWindowIsFullScreen() -> Bool
    func setFocusedWindowFullScreen(_ fullScreen: Bool) -> Bool
}

public extension WindowControlSystemBridging {
    func focusedWindowToken() -> String? {
        focusedWindowFrameAX() == nil ? nil : "focused"
    }

    func focusedWindowIsFullScreen() -> Bool { false }

    func setFocusedWindowFullScreen(_ fullScreen: Bool) -> Bool { false }
}

/// Live Accessibility bridge for the frontmost application's focused window.
public final class SystemWindowControlBridge: WindowControlSystemBridging {
    public static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!

    private let workspace: NSWorkspace

    public init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
    }

    public var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public func openAccessibilitySettings() {
        workspace.open(Self.accessibilitySettingsURL)
    }

    public func currentLayout() -> WindowControlScreenLayout {
        WindowControlScreenLayout.current()
    }

    public func focusedWindowFrameAX() -> CGRect? {
        guard let window = focusedWindow() else { return nil }
        guard let origin = WindowControlAX.pointAttribute(window, kAXPositionAttribute as CFString) else {
            return nil
        }
        guard let size = WindowControlAX.sizeAttribute(window, kAXSizeAttribute as CFString) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    public func setFocusedWindowFrameAX(_ frame: CGRect) -> Bool {
        guard let window = focusedWindow() else { return false }
        if WindowControlAX.boolAttribute(window, "AXFullScreen" as CFString) == true {
            _ = setFullScreen(window, false)
        }
        // Position first so a taller size is not clamped against the current origin, then apply twice.
        let firstPosition = WindowControlAX.setPosition(window, frame.origin)
        let firstSize = WindowControlAX.setSize(window, frame.size)
        let secondPosition = WindowControlAX.setPosition(window, frame.origin)
        let secondSize = WindowControlAX.setSize(window, frame.size)
        return firstSize || firstPosition || secondSize || secondPosition
    }

    public func focusedWindowToken() -> String? {
        guard let window = focusedWindow() else { return nil }
        let pid = workspace.frontmostApplication?.processIdentifier ?? 0
        return "\(pid):\(CFHash(window))"
    }

    public func focusedWindowIsFullScreen() -> Bool {
        guard let window = focusedWindow() else { return false }
        return WindowControlAX.boolAttribute(window, "AXFullScreen" as CFString) == true
    }

    public func setFocusedWindowFullScreen(_ fullScreen: Bool) -> Bool {
        guard let window = focusedWindow() else { return false }
        return setFullScreen(window, fullScreen)
    }

    private func focusedWindow() -> AXUIElement? {
        guard isAccessibilityTrusted else { return nil }
        guard let app = workspace.frontmostApplication, app.processIdentifier > 0 else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        if let focused = WindowControlAX.elementAttribute(appElement, kAXFocusedWindowAttribute as CFString) {
            return usableWindow(focused)
        }
        if let main = WindowControlAX.elementAttribute(appElement, kAXMainWindowAttribute as CFString) {
            return usableWindow(main)
        }
        return nil
    }

    private func usableWindow(_ window: AXUIElement) -> AXUIElement? {
        if WindowControlAX.boolAttribute(window, kAXMinimizedAttribute as CFString) == true {
            return nil
        }
        return window
    }

    private func setFullScreen(_ window: AXUIElement, _ fullScreen: Bool) -> Bool {
        let value: CFBoolean = fullScreen ? kCFBooleanTrue : kCFBooleanFalse
        let status = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, value)
        guard status == .success else { return false }
        let deadline = Date().addingTimeInterval(1.6)
        while Date() < deadline {
            let current = WindowControlAX.boolAttribute(window, "AXFullScreen" as CFString) == true
            if current == fullScreen {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return WindowControlAX.boolAttribute(window, "AXFullScreen" as CFString) == fullScreen
    }
}

enum WindowControlAX {
    static func elementAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let value else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func pointAttribute(_ element: AXUIElement, _ attribute: CFString) -> CGPoint? {
        guard let axValue = axValueAttribute(element, attribute) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func sizeAttribute(_ element: AXUIElement, _ attribute: CFString) -> CGSize? {
        guard let axValue = axValueAttribute(element, attribute) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    static func boolAttribute(_ element: AXUIElement, _ attribute: CFString) -> Bool? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let value else { return nil }
        return value as? Bool
    }

    static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let value else { return nil }
        return value as? String
    }

    @discardableResult
    static func setBool(_ element: AXUIElement, _ attribute: CFString, _ value: Bool) -> Bool {
        let cfValue: CFBoolean = value ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(element, attribute, cfValue) == .success
    }

    @discardableResult
    static func setPosition(_ element: AXUIElement, _ origin: CGPoint) -> Bool {
        var point = origin
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }

    @discardableResult
    static func setSize(_ element: AXUIElement, _ size: CGSize) -> Bool {
        var cgSize = size
        guard let value = AXValueCreate(.cgSize, &cgSize) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
    }

    private static func axValueAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXValue? {
        var value: AnyObject?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success, let value else { return nil }
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}
