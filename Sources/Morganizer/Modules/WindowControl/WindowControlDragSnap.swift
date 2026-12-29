import AppKit
import CoreGraphics
import Foundation

public protocol WindowControlDragSnapTapping: AnyObject {
    var isTapping: Bool { get }
    var onEvent: ((WindowControlResizePointerEvent) -> Bool)? { get set }
    func start() -> Bool
    func stop()
}

public protocol WindowControlSnapPreviewing: AnyObject {
    func show(appKitFrame: CGRect)
    func hide()
}

/// Tracks a Shift-drag and resolves the snap zone under the pointer.
public final class WindowControlDragSnapController {
    public var shortcuts: WindowControlShortcutSet
    public var onSnap: ((WindowControlAction) -> Void)?

    private let system: WindowControlSystemBridging
    private let preview: WindowControlSnapPreviewing
    private var session: Session?

    private struct Session {
        var token: String
        var startAX: CGPoint
        var moved = false
        var target: WindowControlAction?
    }

    public init(
        system: WindowControlSystemBridging,
        preview: WindowControlSnapPreviewing,
        shortcuts: WindowControlShortcutSet = .defaults
    ) {
        self.system = system
        self.preview = preview
        self.shortcuts = shortcuts
    }

    public func cancel() {
        session = nil
        preview.hide()
    }

    /// Returns `true` when the pointer event should be swallowed.
    @discardableResult
    public func handle(_ event: WindowControlResizePointerEvent) -> Bool {
        switch event.kind {
        case .down:
            begin(atAX: event.locationAX)
            return false
        case .dragged:
            return update(mouseAX: event.locationAX, flags: event.flags)
        case .up:
            return finish(flags: event.flags)
        }
    }

    private func begin(atAX point: CGPoint) {
        session = nil
        preview.hide()
        guard system.isAccessibilityTrusted else { return }
        guard let token = system.focusedWindowToken() else { return }
        session = Session(token: token, startAX: point)
    }

    private func update(mouseAX: CGPoint, flags: CGEventFlags) -> Bool {
        guard var session else { return false }
        let dx = mouseAX.x - session.startAX.x
        let dy = mouseAX.y - session.startAX.y
        if hypot(dx, dy) >= 4 {
            session.moved = true
        }
        guard session.moved, flags.contains(.maskShift) else {
            session.target = nil
            preview.hide()
            self.session = session
            return false
        }

        let layout = system.currentLayout()
        let mouseAppKit = WindowControlResizeGeometry.appKitPoint(
            fromAX: mouseAX,
            primaryMaxY: layout.primaryMaxY
        )
        guard let screen = screen(containing: mouseAppKit, screens: layout.screens) else {
            session.target = nil
            preview.hide()
            self.session = session
            return false
        }
        guard let action = WindowControlGeometry.dragSnapAction(
            at: mouseAppKit,
            visibleFrame: screen.visibleFrame,
            screenFrame: screen.frame
        ), shortcuts.isEnabled(action) else {
            session.target = nil
            preview.hide()
            self.session = session
            return false
        }
        if action == .restorePreviousFrame, restoreFrameProvider?(session.token) == nil {
            session.target = nil
            preview.hide()
            self.session = session
            return false
        }
        session.target = action
        self.session = session

        if let previewFrame = previewFrame(
            for: action,
            screen: screen,
            layout: layout
        ) {
            preview.show(appKitFrame: previewFrame)
        } else {
            preview.hide()
        }
        return false
    }

    public var restoreFrameProvider: ((String) -> CGRect?)?

    private func previewFrame(
        for action: WindowControlAction,
        screen: WindowControlScreen,
        layout: WindowControlScreenLayout
    ) -> CGRect? {
        let restoreAX = session.flatMap { restoreFrameProvider?($0.token) }
        let restoreAppKit = restoreAX.map {
            WindowControlGeometry.appKitFrame(fromAX: $0, primaryMaxY: layout.primaryMaxY)
        }
        return WindowControlGeometry.previewFrame(
            for: action,
            visibleFrame: screen.visibleFrame,
            screenFrame: screen.frame,
            restoreFrame: restoreAppKit
        )
    }

    private func finish(flags: CGEventFlags) -> Bool {
        defer {
            session = nil
            preview.hide()
        }
        guard let session, session.moved, flags.contains(.maskShift), let action = session.target else {
            return false
        }
        guard shortcuts.isEnabled(action) else { return false }
        onSnap?(action)
        return false
    }

    private func screen(containing point: CGPoint, screens: [WindowControlScreen]) -> WindowControlScreen? {
        if let match = screens.first(where: { $0.frame.contains(point) }) {
            return match
        }
        return screens.first
    }
}

/// Blue-ish overlay that marks the pending Shift-drag snap target.
public final class WindowControlSnapPreviewPanel: WindowControlSnapPreviewing {
    private var panel: NSPanel?

    public init() {}

    public func show(appKitFrame: CGRect) {
        let panel = existingPanel()
        panel.setFrame(appKitFrame, display: true)
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func existingPanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        let view = NSView(frame: .zero)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(calibratedRed: 0.25, green: 0.52, blue: 0.96, alpha: 0.28).cgColor
        view.layer?.borderColor = NSColor(calibratedRed: 0.30, green: 0.58, blue: 1.0, alpha: 0.9).cgColor
        view.layer?.borderWidth = 2
        view.layer?.cornerRadius = 8
        panel.contentView = view
        self.panel = panel
        return panel
    }
}

/// HID tap for Shift-drag snap. Does not swallow ordinary drags.
public final class WindowControlDragSnapEventTap: WindowControlDragSnapTapping {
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
            callback: windowControlDragSnapEventTapCallback,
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

private func windowControlDragSnapEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    _ = proxy
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<WindowControlDragSnapEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
