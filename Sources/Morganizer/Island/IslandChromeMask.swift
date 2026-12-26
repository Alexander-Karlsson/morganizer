import AppKit
import QuartzCore
import SwiftUI

/// Frame and silhouette helpers that keep the island clipped when AppKit
/// redraws the panel after a display, activation, or expand/collapse change.
enum IslandPanelFrame {
    /// `NSWindow.setFrame(_:display:)` redisplays even when the rect is unchanged.
    /// Dual-display activation hits that path often, so skip no-op updates.
    static func needsUpdate(current: NSRect, target: NSRect) -> Bool {
        current != target
    }

    /// Skip a full panel layout pass when chrome, geometry, and frame are unchanged.
    static func needsApply(
        currentFrame: NSRect,
        targetFrame: NSRect,
        currentGeometry: NotchLayout.ScreenGeometry,
        nextGeometry: NotchLayout.ScreenGeometry,
        currentChrome: IslandChromeStyle,
        nextChrome: IslandChromeStyle,
        currentExpanded: Bool,
        nextExpanded: Bool,
        currentLiveActivity: Bool,
        nextLiveActivity: Bool
    ) -> Bool {
        needsUpdate(current: currentFrame, target: targetFrame)
            || currentGeometry != nextGeometry
            || currentChrome != nextChrome
            || currentExpanded != nextExpanded
            || currentLiveActivity != nextLiveActivity
    }
}

/// AppKit mask for Dynamic Island chrome. SwiftUI `clipShape` can drop for a
/// frame while the hosting view rebuilds; this mask keeps the capsule/rounded
/// silhouette during that redraw.
enum IslandChromeMask {
    /// Inputs that determine the Dynamic Island silhouette path.
    struct Inputs: Equatable {
        var bounds: CGRect
        var screen: NotchLayout.ScreenGeometry
        var expanded: Bool
        var liveActivity: Bool
        var flipped: Bool
        var chrome: IslandChromeStyle
    }

    static func needsRebuild(previous: Inputs?, next: Inputs) -> Bool {
        previous != next
    }

    static func usesAppKitMask(for chrome: IslandChromeStyle) -> Bool {
        chrome == .dynamicIsland
    }

    static func cornerRadius(expanded: Bool) -> CGFloat {
        expanded ? MorganizerTheme.Radius.expandedBottom : NotchLayout.dynamicIslandHeight / 2
    }

    /// Visual island rect in the hosting view's coordinates.
    /// Compact chrome is top-aligned; leftover panel height is hover slop.
    /// `NSHostingView` is flipped, so the top edge is `minY`.
    static func maskRect(
        panelBounds: CGRect,
        screen: NotchLayout.ScreenGeometry,
        expanded: Bool,
        liveActivity: Bool,
        flipped: Bool = true
    ) -> CGRect {
        if expanded {
            return panelBounds
        }
        let visual = NotchLayout.compactVisualSize(
            for: screen,
            liveActivity: liveActivity,
            chrome: .dynamicIsland
        )
        let width = min(visual.width, panelBounds.width)
        let height = min(visual.height, panelBounds.height)
        let x = panelBounds.minX + (panelBounds.width - width) / 2
        let y = flipped ? panelBounds.minY : panelBounds.maxY - height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func path(
        panelBounds: CGRect,
        screen: NotchLayout.ScreenGeometry,
        expanded: Bool,
        liveActivity: Bool,
        flipped: Bool = true
    ) -> CGPath {
        let rect = maskRect(
            panelBounds: panelBounds,
            screen: screen,
            expanded: expanded,
            liveActivity: liveActivity,
            flipped: flipped
        )
        let radius = min(cornerRadius(expanded: expanded), min(rect.width, rect.height) / 2)
        let shape = DynamicIslandShape(cornerRadius: radius)
            .path(in: CGRect(origin: .zero, size: rect.size))
        var transform: CGAffineTransform
        if flipped {
            transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
        } else {
            // SwiftUI paths are y-down; unflipped AppKit layers are y-up.
            transform = CGAffineTransform(translationX: rect.minX, y: rect.maxY)
                .scaledBy(x: 1, y: -1)
        }
        return shape.cgPath.copy(using: &transform) ?? CGPath(
            roundedRect: rect,
            cornerWidth: max(0, radius),
            cornerHeight: max(0, radius),
            transform: nil
        )
    }

    static func makeMaskLayer() -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.fillColor = NSColor.black.cgColor
        layer.actions = [
            "path": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "hidden": NSNull()
        ]
        return layer
    }
}
