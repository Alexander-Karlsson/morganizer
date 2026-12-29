import AppKit
import Carbon
import CoreGraphics
import Foundation

public struct WindowControlArrowEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case down
        case up
    }

    public var kind: Kind
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var isRepeat: Bool

    public init(kind: Kind, keyCode: UInt32, modifiers: UInt32, isRepeat: Bool) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

public protocol WindowControlArrowTapping: AnyObject {
    var isTapping: Bool { get }
    var onEvent: ((WindowControlArrowEvent) -> Bool)? { get set }
    func start() -> Bool
    func stop()
}

/// Resolves single-arrow snaps and two-arrow quarter chords. A chord wins over a single arrow.
public final class WindowControlArrowChordController {
    public var shortcuts: WindowControlShortcutSet
    public var onAction: ((WindowControlAction) -> Void)?

    private var pressedArrows: [UInt32] = []
    private var pendingSingle: WindowControlAction?
    private var chordFired = false

    public init(shortcuts: WindowControlShortcutSet = .defaults) {
        self.shortcuts = shortcuts
    }

    public func reset() {
        pressedArrows.removeAll()
        pendingSingle = nil
        chordFired = false
    }

    /// Returns `true` when the key event should be swallowed.
    @discardableResult
    public func handle(_ event: WindowControlArrowEvent) -> Bool {
        guard WindowControlCarbonHotkey.isArrowKey(event.keyCode) else { return false }

        switch event.kind {
        case .down:
            return handleDown(event)
        case .up:
            return handleUp(event)
        }
    }

    private func handleDown(_ event: WindowControlArrowEvent) -> Bool {
        if event.isRepeat {
            return pendingSingle != nil || chordFired || !pressedArrows.isEmpty
        }

        if let action = matchingBoundAction(keyCode: event.keyCode, modifiers: event.modifiers) {
            if !pressedArrows.contains(event.keyCode) {
                pressedArrows.append(event.keyCode)
            }
            if pressedArrows.count >= 2,
               event.modifiers == WindowControlShortcutSet.chordModifiers,
               let first = pressedArrows.dropLast().last,
               let corner = WindowControlShortcutSet.cornerAction(first: first, second: event.keyCode),
               shortcuts.isEnabled(corner) {
                pendingSingle = nil
                chordFired = true
                onAction?(corner)
                return true
            }
            pendingSingle = action
            return true
        }

        // Default Control-Option chords still work when a corner has no dedicated shortcut.
        if event.modifiers == WindowControlShortcutSet.chordModifiers,
           WindowControlShortcutSet.singleArrowAction(for: event.keyCode) != nil {
            if !pressedArrows.contains(event.keyCode) {
                pressedArrows.append(event.keyCode)
            }
            if pressedArrows.count >= 2,
               let first = pressedArrows.dropLast().last,
               let corner = WindowControlShortcutSet.cornerAction(first: first, second: event.keyCode),
               shortcuts.isEnabled(corner) {
                pendingSingle = nil
                chordFired = true
                onAction?(corner)
                return true
            }
            if let single = WindowControlShortcutSet.singleArrowAction(for: event.keyCode),
               shortcuts.isEnabled(single),
               shortcuts[single] == KeyboardShortcut(
                keyCode: event.keyCode,
                modifiers: event.modifiers
               ) {
                pendingSingle = single
                return true
            }
            return !pressedArrows.isEmpty
        }

        return false
    }

    private func handleUp(_ event: WindowControlArrowEvent) -> Bool {
        let wasTracking = pressedArrows.contains(event.keyCode) || pendingSingle != nil || chordFired
        pressedArrows.removeAll { $0 == event.keyCode }
        if pressedArrows.isEmpty {
            if !chordFired, let action = pendingSingle, shortcuts.isEnabled(action) {
                onAction?(action)
            }
            pendingSingle = nil
            chordFired = false
        }
        return wasTracking
    }

    private func matchingBoundAction(keyCode: UInt32, modifiers: UInt32) -> WindowControlAction? {
        let shortcut = KeyboardShortcut(keyCode: keyCode, modifiers: modifiers)
        return shortcuts.action(matching: shortcut)
    }
}

/// HID tap for arrow keys used by snap, restore, fullscreen, and quarter chords.
public final class WindowControlArrowEventTap: WindowControlArrowTapping {
    public private(set) var isTapping = false
    public var onEvent: ((WindowControlArrowEvent) -> Bool)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init() {}

    deinit {
        stop()
    }

    public func start() -> Bool {
        if isTapping { return true }
        let mask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: windowControlArrowEventTapCallback,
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

        let kind: WindowControlArrowEvent.Kind
        switch type {
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        default:
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        let modifiers = KeyboardShortcut.carbonModifiers(from: NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)))
        let arrow = WindowControlArrowEvent(
            kind: kind,
            keyCode: keyCode,
            modifiers: modifiers,
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        )
        if onEvent?(arrow) == true {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}

private func windowControlArrowEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    _ = proxy
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<WindowControlArrowEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
