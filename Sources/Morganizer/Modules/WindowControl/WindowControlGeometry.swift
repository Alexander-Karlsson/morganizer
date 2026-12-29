import CoreGraphics
import Foundation

/// AppKit display geometry used by window-control calculations.
/// `frame` and `visibleFrame` use AppKit coordinates (origin at the bottom-left of the primary display).
public struct WindowControlScreen: Equatable, Sendable {
    public var frame: CGRect
    public var visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Pure geometry for moving, resizing, and centering windows across displays.
public enum WindowControlGeometry {
    public static let sixteenNineWidth: CGFloat = 16
    public static let sixteenNineHeight: CGFloat = 9

    /// Converts an Accessibility frame (top-left origin of the primary display) into AppKit space.
    public static func appKitFrame(fromAX axFrame: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: axFrame.origin.x,
            y: primaryMaxY - axFrame.origin.y - axFrame.height,
            width: axFrame.width,
            height: axFrame.height
        )
    }

    /// Converts an AppKit frame into Accessibility space (top-left origin of the primary display).
    public static func axFrame(fromAppKit appKitFrame: CGRect, primaryMaxY: CGFloat) -> CGRect {
        CGRect(
            x: appKitFrame.origin.x,
            y: primaryMaxY - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    /// Display that owns the window: largest intersection with `frame`, then center-point containment.
    public static func screenIndex(containing windowFrame: CGRect, screens: [WindowControlScreen]) -> Int? {
        guard !screens.isEmpty else { return nil }

        var bestIndex: Int?
        var bestArea: CGFloat = 0
        for (index, screen) in screens.enumerated() {
            let area = intersectionArea(windowFrame, screen.frame)
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        if let bestIndex, bestArea > 0 {
            return bestIndex
        }

        let center = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        if let index = screens.firstIndex(where: { $0.frame.contains(center) }) {
            return index
        }
        return 0
    }

    public static func nextScreenIndex(after index: Int, count: Int) -> Int? {
        guard count > 1, index >= 0, index < count else { return nil }
        return (index + 1) % count
    }

    /// Maps `frame` from `sourceVisible` into `targetVisible`, preserving relative origin and size when possible.
    public static func mappedFrame(
        _ frame: CGRect,
        from sourceVisible: CGRect,
        to targetVisible: CGRect
    ) -> CGRect {
        let width = min(max(frame.width, 0), max(targetVisible.width, 0))
        let height = min(max(frame.height, 0), max(targetVisible.height, 0))
        let relativeX = sourceVisible.width > 0 ? (frame.minX - sourceVisible.minX) / sourceVisible.width : 0
        let relativeY = sourceVisible.height > 0 ? (frame.minY - sourceVisible.minY) / sourceVisible.height : 0
        let mapped = CGRect(
            x: targetVisible.minX + relativeX * targetVisible.width,
            y: targetVisible.minY + relativeY * targetVisible.height,
            width: width,
            height: height
        )
        return clamped(mapped, inside: targetVisible, resizeIfNeeded: true)
    }

    /// AppKit frame after moving to the next display, or `nil` when there is nothing to do.
    public static func frameMovedToNextDisplay(
        windowFrame: CGRect,
        screens: [WindowControlScreen]
    ) -> CGRect? {
        guard screens.count > 1 else { return nil }
        guard let sourceIndex = screenIndex(containing: windowFrame, screens: screens) else { return nil }
        guard let targetIndex = nextScreenIndex(after: sourceIndex, count: screens.count) else { return nil }
        return mappedFrame(
            windowFrame,
            from: screens[sourceIndex].visibleFrame,
            to: screens[targetIndex].visibleFrame
        )
    }

    /// Forces 16:9 from the current size, preserving center and clamping into `visibleFrame`.
    public static func sixteenNineFrame(windowFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        var newHeight = min(windowFrame.height, visibleFrame.height)
        var newWidth = (newHeight * sixteenNineWidth / sixteenNineHeight).rounded()
        if newWidth > visibleFrame.width {
            newWidth = visibleFrame.width
            newHeight = (newWidth * sixteenNineHeight / sixteenNineWidth).rounded()
        }
        let centered = CGRect(
            x: windowFrame.midX - newWidth / 2,
            y: windowFrame.midY - newHeight / 2,
            width: newWidth,
            height: newHeight
        )
        return clamped(centered, inside: visibleFrame, resizeIfNeeded: true)
    }

    /// Centers the window in `visibleFrame`, keeping size and clamping so it stays inside.
    public static func centeredFrame(windowFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        let centered = CGRect(
            x: visibleFrame.midX - windowFrame.width / 2,
            y: visibleFrame.midY - windowFrame.height / 2,
            width: windowFrame.width,
            height: windowFrame.height
        )
        return clamped(centered, inside: visibleFrame, resizeIfNeeded: false)
    }

    /// Left half of `visibleFrame`. Odd leftover pixels go to the right half so the two tiles meet.
    public static func leftHalfFrame(visibleFrame: CGRect) -> CGRect {
        let width = (visibleFrame.width / 2).rounded(.down)
        let frame = CGRect(
            x: visibleFrame.minX,
            y: visibleFrame.minY,
            width: width,
            height: visibleFrame.height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    /// Right half of `visibleFrame`, including any leftover pixel from an odd width.
    public static func rightHalfFrame(visibleFrame: CGRect) -> CGRect {
        let leftWidth = (visibleFrame.width / 2).rounded(.down)
        let frame = CGRect(
            x: visibleFrame.minX + leftWidth,
            y: visibleFrame.minY,
            width: visibleFrame.width - leftWidth,
            height: visibleFrame.height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    /// Top half of `visibleFrame`. Odd leftover pixels go to the top so the two rows meet.
    public static func topHalfHeight(visibleFrame: CGRect) -> CGFloat {
        let bottom = (visibleFrame.height / 2).rounded(.down)
        return visibleFrame.height - bottom
    }

    /// Bottom half of `visibleFrame`.
    public static func bottomHalfHeight(visibleFrame: CGRect) -> CGFloat {
        (visibleFrame.height / 2).rounded(.down)
    }

    public static func topLeftQuarterFrame(visibleFrame: CGRect) -> CGRect {
        let left = leftHalfFrame(visibleFrame: visibleFrame)
        let height = topHalfHeight(visibleFrame: visibleFrame)
        let frame = CGRect(
            x: left.minX,
            y: visibleFrame.maxY - height,
            width: left.width,
            height: height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    public static func topRightQuarterFrame(visibleFrame: CGRect) -> CGRect {
        let right = rightHalfFrame(visibleFrame: visibleFrame)
        let height = topHalfHeight(visibleFrame: visibleFrame)
        let frame = CGRect(
            x: right.minX,
            y: visibleFrame.maxY - height,
            width: right.width,
            height: height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    public static func bottomLeftQuarterFrame(visibleFrame: CGRect) -> CGRect {
        let left = leftHalfFrame(visibleFrame: visibleFrame)
        let height = bottomHalfHeight(visibleFrame: visibleFrame)
        let frame = CGRect(
            x: left.minX,
            y: visibleFrame.minY,
            width: left.width,
            height: height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    public static func bottomRightQuarterFrame(visibleFrame: CGRect) -> CGRect {
        let right = rightHalfFrame(visibleFrame: visibleFrame)
        let height = bottomHalfHeight(visibleFrame: visibleFrame)
        let frame = CGRect(
            x: right.minX,
            y: visibleFrame.minY,
            width: right.width,
            height: height
        )
        return clamped(frame, inside: visibleFrame, resizeIfNeeded: true)
    }

    /// Snap target for a Shift-drag pointer in AppKit coordinates, or `nil` when the pointer is not in a zone.
    public static func dragSnapAction(
        at point: CGPoint,
        visibleFrame: CGRect,
        screenFrame: CGRect
    ) -> WindowControlAction? {
        let cornerX = max(72, visibleFrame.width * 0.16)
        let cornerY = max(56, visibleFrame.height * 0.16)
        let edgeX = max(36, visibleFrame.width * 0.10)
        let edgeY = max(28, visibleFrame.height * 0.10)

        let nearLeft = point.x <= visibleFrame.minX + cornerX
        let nearRight = point.x >= visibleFrame.maxX - cornerX
        let nearTop = point.y >= visibleFrame.maxY - cornerY || point.y >= screenFrame.maxY - edgeY
        let nearBottom = point.y <= visibleFrame.minY + cornerY || point.y <= screenFrame.minY + edgeY
        let inLeftEdge = point.x <= visibleFrame.minX + edgeX
        let inRightEdge = point.x >= visibleFrame.maxX - edgeX
        let inTopEdge = point.y >= visibleFrame.maxY - edgeY || point.y >= screenFrame.maxY - edgeY
        let inBottomEdge = point.y <= visibleFrame.minY + edgeY || point.y <= screenFrame.minY + edgeY

        if nearLeft && nearTop { return .snapTopLeftQuarter }
        if nearRight && nearTop { return .snapTopRightQuarter }
        if nearLeft && nearBottom { return .snapBottomLeftQuarter }
        if nearRight && nearBottom { return .snapBottomRightQuarter }
        if inLeftEdge { return .snapLeftHalf }
        if inRightEdge { return .snapRightHalf }
        if inTopEdge { return .enterFullScreen }
        if inBottomEdge { return .restorePreviousFrame }
        return nil
    }

    public static func previewFrame(
        for action: WindowControlAction,
        visibleFrame: CGRect,
        screenFrame: CGRect,
        restoreFrame: CGRect?
    ) -> CGRect? {
        switch action {
        case .snapLeftHalf:
            return leftHalfFrame(visibleFrame: visibleFrame)
        case .snapRightHalf:
            return rightHalfFrame(visibleFrame: visibleFrame)
        case .snapTopLeftQuarter:
            return topLeftQuarterFrame(visibleFrame: visibleFrame)
        case .snapTopRightQuarter:
            return topRightQuarterFrame(visibleFrame: visibleFrame)
        case .snapBottomLeftQuarter:
            return bottomLeftQuarterFrame(visibleFrame: visibleFrame)
        case .snapBottomRightQuarter:
            return bottomRightQuarterFrame(visibleFrame: visibleFrame)
        case .enterFullScreen:
            return screenFrame
        case .restorePreviousFrame:
            return restoreFrame
        case .moveToNextDisplay, .forceSixteenNine, .center:
            return nil
        }
    }

    public static func visibleFrame(
        for windowFrame: CGRect,
        screens: [WindowControlScreen]
    ) -> CGRect? {
        guard let index = screenIndex(containing: windowFrame, screens: screens) else { return nil }
        return screens[index].visibleFrame
    }

    /// Clamps origin so the window stays inside `bounds`. Optionally shrinks oversized windows.
    public static func clamped(
        _ frame: CGRect,
        inside bounds: CGRect,
        resizeIfNeeded: Bool
    ) -> CGRect {
        var result = frame
        if resizeIfNeeded {
            result.size.width = min(max(result.width, 0), max(bounds.width, 0))
            result.size.height = min(max(result.height, 0), max(bounds.height, 0))
        }

        if result.width <= bounds.width {
            result.origin.x = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        } else {
            result.origin.x = bounds.minX
        }

        if result.height <= bounds.height {
            result.origin.y = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        } else {
            // Keep the top edge at the visible top so the window does not cover the menu bar.
            result.origin.y = bounds.maxY - result.height
        }
        return result
    }

    private static func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, !intersection.isInfinite else { return 0 }
        return max(0, intersection.width) * max(0, intersection.height)
    }
}
