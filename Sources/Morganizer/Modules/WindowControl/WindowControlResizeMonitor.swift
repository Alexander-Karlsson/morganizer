import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Window under the pointer, with the frame and size limits needed for a resize session.
public struct WindowControlResizeTarget: Equatable, Sendable {
    public var frameAX: CGRect
    public var limits: WindowControlResizeLimits

    public init(frameAX: CGRect, limits: WindowControlResizeLimits) {
        self.frameAX = frameAX
        self.limits = limits
    }
}

public protocol WindowControlResizeBridging: AnyObject {
    var isAccessibilityTrusted: Bool { get }
    func currentLayout() -> WindowControlScreenLayout
    func target(atAX point: CGPoint) -> WindowControlResizeTarget?
    func applyFrameAX(_ frame: CGRect) -> Bool
}

public protocol WindowControlResizeTapping: AnyObject {
    var isTapping: Bool { get }
    var onEvent: ((WindowControlResizePointerEvent) -> Bool)? { get set }
    func start() -> Bool
    func stop()
}

public struct WindowControlResizePointerEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case down
        case dragged
        case up
    }

    public var kind: Kind
    public var locationAX: CGPoint
    public var flags: CGEventFlags

    public init(kind: Kind, locationAX: CGPoint, flags: CGEventFlags) {
        self.kind = kind
        self.locationAX = locationAX
        self.flags = flags
    }
}

/// Applies centered resize while the configured modifier is held during an edge or corner drag.
public final class WindowControlResizeController {
    public var settings: WindowControlSymmetricResizeSettings

    private let bridge: WindowControlResizeBridging
    private var session: Session?

    private struct Session {
        var originalAppKit: CGRect
        var handle: WindowControlResizeHandle
        var limits: WindowControlResizeLimits
        var visibleAppKit: CGRect
        var primaryMaxY: CGFloat
    }

    public init(
        bridge: WindowControlResizeBridging,
        settings: WindowControlSymmetricResizeSettings = .defaults
    ) {
        self.bridge = bridge
        self.settings = settings
    }

    /// Returns `true` when the pointer event should be swallowed.
    @discardableResult
    public func handle(_ event: WindowControlResizePointerEvent) -> Bool {
        switch event.kind {
        case .down:
            beginSession(atAX: event.locationAX)
            return false
        case .dragged:
            return applySymmetricResizeIfNeeded(mouseAX: event.locationAX, flags: event.flags)
        case .up:
            session = nil
            return false
        }
    }

    public func cancel() {
        session = nil
    }

    private func beginSession(atAX point: CGPoint) {
        session = nil
        guard settings.isEnabled, bridge.isAccessibilityTrusted else { return }
        guard let target = bridge.target(atAX: point) else { return }
        let layout = bridge.currentLayout()
        let appKit = WindowControlGeometry.appKitFrame(
            fromAX: target.frameAX,
            primaryMaxY: layout.primaryMaxY
        )
        let mouseAppKit = WindowControlResizeGeometry.appKitPoint(
            fromAX: point,
            primaryMaxY: layout.primaryMaxY
        )
        guard let handle = WindowControlResizeGeometry.handle(at: mouseAppKit, windowFrame: appKit) else {
            return
        }
        guard let visible = WindowControlGeometry.visibleFrame(
            for: appKit,
            screens: layout.screens
        ) else { return }
        session = Session(
            originalAppKit: appKit,
            handle: handle,
            limits: target.limits,
            visibleAppKit: visible,
            primaryMaxY: layout.primaryMaxY
        )
    }

    private func applySymmetricResizeIfNeeded(mouseAX: CGPoint, flags: CGEventFlags) -> Bool {
        guard settings.isEnabled, let session else { return false }
        guard sessionModifierIsPressed(flags) else { return false }
        let mouseAppKit = WindowControlResizeGeometry.appKitPoint(
            fromAX: mouseAX,
            primaryMaxY: session.primaryMaxY
        )
        let nextAppKit = WindowControlResizeGeometry.symmetricFrame(
            originalFrame: session.originalAppKit,
            handle: session.handle,
            mouse: mouseAppKit,
            limits: session.limits,
            visibleFrame: session.visibleAppKit
        )
        let nextAX = WindowControlGeometry.axFrame(
            fromAppKit: nextAppKit,
            primaryMaxY: session.primaryMaxY
        )
        _ = bridge.applyFrameAX(nextAX)
        return true
    }

    private func sessionModifierIsPressed(_ flags: CGEventFlags) -> Bool {
        settings.modifier.isPressed(in: flags)
    }
}

/// Live Accessibility hit-testing for the window under the pointer.
public final class SystemWindowControlResizeBridge: WindowControlResizeBridging {
    private var activeWindow: AXUIElement?

    public init() {}

    public var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public func currentLayout() -> WindowControlScreenLayout {
        WindowControlScreenLayout.current()
    }

    public func target(atAX point: CGPoint) -> WindowControlResizeTarget? {
        activeWindow = nil
        guard isAccessibilityTrusted else { return nil }
        guard let window = windowElement(atAX: point) else { return nil }
        guard let origin = WindowControlAX.pointAttribute(window, kAXPositionAttribute as CFString) else {
            return nil
        }
        guard let size = WindowControlAX.sizeAttribute(window, kAXSizeAttribute as CFString) else {
            return nil
        }
        activeWindow = window
        return WindowControlResizeTarget(
            frameAX: CGRect(origin: origin, size: size),
            limits: WindowControlResizeLimits(
                minSize: WindowControlAX.sizeAttribute(window, "AXMinSize" as CFString)
                    ?? WindowControlResizeLimits.fallback.minSize,
                maxSize: WindowControlAX.sizeAttribute(window, "AXMaxSize" as CFString)
                    ?? WindowControlResizeLimits.fallback.maxSize
            )
        )
    }

    public func applyFrameAX(_ frame: CGRect) -> Bool {
        guard let window = activeWindow else { return false }
        let firstSize = WindowControlAX.setSize(window, frame.size)
        let firstPosition = WindowControlAX.setPosition(window, frame.origin)
        let secondSize = WindowControlAX.setSize(window, frame.size)
        let secondPosition = WindowControlAX.setPosition(window, frame.origin)
        return firstSize || firstPosition || secondSize || secondPosition
    }

    private func windowElement(atAX point: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(
            system,
            Float(point.x),
            Float(point.y),
            &element
        )
        guard status == .success, var current = element else { return nil }

        for _ in 0..<8 {
            if WindowControlAX.stringAttribute(current, kAXRoleAttribute as CFString) == (kAXWindowRole as String) {
                if WindowControlAX.boolAttribute(current, kAXMinimizedAttribute as CFString) == true {
                    return nil
                }
                if WindowControlAX.boolAttribute(current, "AXFullScreen" as CFString) == true {
                    return nil
                }
                return current
            }
            guard let parent = WindowControlAX.elementAttribute(current, kAXParentAttribute as CFString) else {
                return nil
            }
            current = parent
        }
        return nil
    }
}

/// HID event tap for left-button resize drags.
public final class WindowControlResizeEventTap: WindowControlResizeTapping {
    public private(set) var isTapping = false
    public var onEvent: ((WindowControlResizePointerEvent) -> Bool)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init() {}

    deinit {
        stop()
    }

    public func start() -> Bool {
        if isTapping { return true }
        let mask =
            (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: windowControlResizeEventTapCallback,
            userInfo: userInfo
        ) else {
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            return false
        }
        tap = created
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        isTapping = true
        return true
    }

    public func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        isTapping = false
        onEvent = nil
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let kind: WindowControlResizePointerEvent.Kind
        switch type {
        case .leftMouseDown: kind = .down
        case .leftMouseDragged: kind = .dragged
        case .leftMouseUp: kind = .up
        default:
            return Unmanaged.passUnretained(event)
        }

        let pointer = WindowControlResizePointerEvent(
            kind: kind,
            locationAX: event.location,
            flags: event.flags
        )
        if onEvent?(pointer) == true {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

private func windowControlResizeEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    _ = proxy
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<WindowControlResizeEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
