import CoreGraphics
import Foundation

/// Edge or corner used while dragging to resize a window.
public enum WindowControlResizeHandle: Equatable, Sendable {
    case left
    case right
    case top
    case bottom
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var movesLeft: Bool {
        switch self {
        case .left, .topLeft, .bottomLeft: return true
        case .right, .top, .bottom, .topRight, .bottomRight: return false
        }
    }

    public var movesRight: Bool {
        switch self {
        case .right, .topRight, .bottomRight: return true
        case .left, .top, .bottom, .topLeft, .bottomLeft: return false
        }
    }

    public var movesTop: Bool {
        switch self {
        case .top, .topLeft, .topRight: return true
        case .bottom, .left, .right, .bottomLeft, .bottomRight: return false
        }
    }

    public var movesBottom: Bool {
        switch self {
        case .bottom, .bottomLeft, .bottomRight: return true
        case .top, .left, .right, .topLeft, .topRight: return false
        }
    }
}

/// Modifier that turns a window resize into a centered, symmetric resize.
public enum WindowControlSymmetricResizeModifier: String, Codable, CaseIterable, Sendable, Identifiable {
    case option
    case control

    public var id: String { rawValue }

    public var settingsTitle: String {
        switch self {
        case .option: return "Option"
        case .control: return "Control"
        }
    }

    public func isPressed(in flags: CGEventFlags) -> Bool {
        switch self {
        case .option: return flags.contains(.maskAlternate)
        case .control: return flags.contains(.maskControl)
        }
    }
}

/// Persisted symmetric-resize preferences.
public struct WindowControlSymmetricResizeSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var modifier: WindowControlSymmetricResizeModifier

    public static let defaults = WindowControlSymmetricResizeSettings(
        isEnabled: true,
        modifier: .option
    )

    public init(isEnabled: Bool, modifier: WindowControlSymmetricResizeModifier) {
        self.isEnabled = isEnabled
        self.modifier = modifier
    }
}

public struct WindowControlSymmetricResizeStore {
    public static let defaultsKey = "se.golife.morganizer.module.window-control.symmetric-resize"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> WindowControlSymmetricResizeSettings {
        guard let data = defaults.data(forKey: Self.defaultsKey) else {
            return .defaults
        }
        guard let decoded = try? JSONDecoder().decode(WindowControlSymmetricResizeSettings.self, from: data) else {
            return .defaults
        }
        return decoded
    }

    public func save(_ settings: WindowControlSymmetricResizeSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

/// Size limits reported by the window, with safe fallbacks when the attributes are missing.
public struct WindowControlResizeLimits: Equatable, Sendable {
    public var minSize: CGSize
    public var maxSize: CGSize

    public static let fallback = WindowControlResizeLimits(
        minSize: CGSize(width: 64, height: 64),
        maxSize: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    )

    public init(minSize: CGSize, maxSize: CGSize) {
        self.minSize = CGSize(
            width: max(minSize.width, 1),
            height: max(minSize.height, 1)
        )
        self.maxSize = CGSize(
            width: max(maxSize.width, self.minSize.width),
            height: max(maxSize.height, self.minSize.height)
        )
    }
}

/// Pure geometry for detecting resize handles and applying a centered symmetric resize.
public enum WindowControlResizeGeometry {
    public static let edgeSlop: CGFloat = 8

    /// Handle under `point` for `windowFrame`, both in the same coordinate space.
    public static func handle(
        at point: CGPoint,
        windowFrame: CGRect,
        slop: CGFloat = edgeSlop
    ) -> WindowControlResizeHandle? {
        let expanded = windowFrame.insetBy(dx: -slop, dy: -slop)
        guard expanded.contains(point) else { return nil }

        let nearLeft = abs(point.x - windowFrame.minX) <= slop
        let nearRight = abs(point.x - windowFrame.maxX) <= slop
        let nearBottom = abs(point.y - windowFrame.minY) <= slop
        let nearTop = abs(point.y - windowFrame.maxY) <= slop

        switch (nearLeft, nearRight, nearBottom, nearTop) {
        case (true, _, true, _): return .bottomLeft
        case (true, _, _, true): return .topLeft
        case (_, true, true, _): return .bottomRight
        case (_, true, _, true): return .topRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .bottom
        case (_, _, _, true): return .top
        default: return nil
        }
    }

    /// Converts a Quartz / Accessibility point (top-left origin) into AppKit space.
    public static func appKitPoint(fromAX point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    /// Converts an AppKit point into Quartz / Accessibility space.
    public static func axPoint(fromAppKit point: CGPoint, primaryMaxY: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryMaxY - point.y)
    }

    /// Resizes `originalFrame` so the dragged handle follows `mouse`, mirroring the opposite edges around the original center.
    public static func symmetricFrame(
        originalFrame: CGRect,
        handle: WindowControlResizeHandle,
        mouse: CGPoint,
        limits: WindowControlResizeLimits,
        visibleFrame: CGRect
    ) -> CGRect {
        let center = CGPoint(x: originalFrame.midX, y: originalFrame.midY)
        var minX = originalFrame.minX
        var maxX = originalFrame.maxX
        var minY = originalFrame.minY
        var maxY = originalFrame.maxY

        if handle.movesLeft {
            minX = mouse.x
            maxX = (2 * center.x) - minX
        } else if handle.movesRight {
            maxX = mouse.x
            minX = (2 * center.x) - maxX
        }

        if handle.movesBottom {
            minY = mouse.y
            maxY = (2 * center.y) - minY
        } else if handle.movesTop {
            maxY = mouse.y
            minY = (2 * center.y) - maxY
        }

        var width = maxX - minX
        var height = maxY - minY
        if width < 0 { width = limits.minSize.width }
        if height < 0 { height = limits.minSize.height }

        width = min(max(width, limits.minSize.width), limits.maxSize.width)
        height = min(max(height, limits.minSize.height), limits.maxSize.height)

        let maxWidthAroundCenter = max(
            0,
            2 * min(center.x - visibleFrame.minX, visibleFrame.maxX - center.x)
        )
        let maxHeightAroundCenter = max(
            0,
            2 * min(center.y - visibleFrame.minY, visibleFrame.maxY - center.y)
        )
        if maxWidthAroundCenter > 0 {
            width = min(width, max(maxWidthAroundCenter, limits.minSize.width))
        }
        if maxHeightAroundCenter > 0 {
            height = min(height, max(maxHeightAroundCenter, limits.minSize.height))
        }
        width = min(width, max(visibleFrame.width, 0))
        height = min(height, max(visibleFrame.height, 0))

        let centered = CGRect(
            x: center.x - width / 2,
            y: center.y - height / 2,
            width: width,
            height: height
        )
        return WindowControlGeometry.clamped(centered, inside: visibleFrame, resizeIfNeeded: true)
    }
}
