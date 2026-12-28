import AppKit
import Combine
import Foundation

/// Shared reactive state for Island expand/collapse (hotkey, menu bar, hover, click, file drag).
public final class IslandViewModel: ObservableObject {
    public static let shelfModuleID = "shelf"
    public static let mediaModuleID = "media"

    @Published public private(set) var expanded = false
    @Published public private(set) var pinnedOpen = false
    @Published public private(set) var compactLiveActivity = false
    @Published public private(set) var compactLiveModuleID: String?
    @Published public var selectedModuleID: String?
    @Published public private(set) var fileDragActive = false
    /// True while a genuine file drag is underway, even before it reaches the island.
    @Published public private(set) var fileDragSessionActive = false
    @Published public var screenGeometry = NotchLayout.ScreenGeometry(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)
    )

    public var onWillExpand: (() -> Void)?

    private var hoverEnterWorkItem: DispatchWorkItem?
    private var hoverExitWorkItem: DispatchWorkItem?
    private var keepExpandedAfterDrop = false
    private var tabDragPointerExited: Bool?

    public init() {}

    deinit {
        cancelHoverTimers()
    }

    public func resetForLaunch() {
        cancelHoverTimers()
        tabDragPointerExited = nil
        expanded = false
        pinnedOpen = false
        fileDragActive = false
        fileDragSessionActive = false
        keepExpandedAfterDrop = false
    }

    public func stop() {
        cancelHoverTimers()
        tabDragPointerExited = nil
        fileDragActive = false
        fileDragSessionActive = false
        keepExpandedAfterDrop = false
    }

    public func setFileDragSessionActive(_ active: Bool) {
        guard fileDragSessionActive != active else { return }
        fileDragSessionActive = active
    }

    public func setCompactLiveActivity(_ active: Bool, moduleID: String?) {
        let resolvedID = active ? moduleID : nil
        guard compactLiveActivity != active || compactLiveModuleID != resolvedID else { return }
        compactLiveActivity = active
        compactLiveModuleID = resolvedID
    }

    public func toggleExpanded() {
        cancelHoverTimers()
        if expanded {
            collapse()
        } else {
            expand(pinned: true)
        }
    }

    public func hoverEntered() {
        hoverExitWorkItem?.cancel()
        hoverExitWorkItem = nil
        if tabDragPointerExited != nil { tabDragPointerExited = false }
        keepExpandedAfterDrop = false
        guard !expanded else { return }

        hoverEnterWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.expanded else { return }
            self.expand(pinned: false)
        }
        hoverEnterWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MorganizerTheme.hoverEnterDelay, execute: work)
    }

    public func hoverExited() {
        hoverEnterWorkItem?.cancel()
        hoverEnterWorkItem = nil
        guard !fileDragActive else { return }
        guard expanded, !pinnedOpen else { return }
        if tabDragPointerExited != nil {
            tabDragPointerExited = true
            return
        }

        hoverExitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.collapse()
        }
        hoverExitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MorganizerTheme.hoverExitGrace, execute: work)
    }

    func beginTabDrag() {
        guard tabDragPointerExited == nil else { return }
        tabDragPointerExited = hoverExitWorkItem != nil
        hoverExitWorkItem?.cancel()
        hoverExitWorkItem = nil
    }

    func endTabDrag() {
        guard let pointerExited = tabDragPointerExited else { return }
        tabDragPointerExited = nil
        if pointerExited { hoverExited() }
    }

    /// Compact chrome tapped — expand and pin.
    /// Pass `openingModuleID` to land on a specific tab, such as Media while music plays.
    public func compactTapped(openingModuleID: String? = nil) {
        cancelHoverTimers()
        if let openingModuleID {
            selectedModuleID = openingModuleID
        }
        expand(pinned: true)
    }

    public func togglePinned() {
        compactTapped()
    }

    public func pointerDownOutside() {
        cancelHoverTimers()
        collapse()
    }

    /// File drag entered the notch. Expand immediately and show the Shelf.
    public func fileDragEntered(shelfModuleID: String = IslandViewModel.shelfModuleID) {
        cancelHoverTimers()
        keepExpandedAfterDrop = false
        fileDragActive = true
        selectedModuleID = shelfModuleID
        if !expanded {
            expand(pinned: false)
        }
    }

    public func fileDragUpdated() {
        guard fileDragActive else {
            fileDragEntered()
            return
        }
        hoverExitWorkItem?.cancel()
        hoverExitWorkItem = nil
    }

    /// File drag left without dropping. Collapse after the standard exit delay.
    public func fileDragExited() {
        guard fileDragActive || keepExpandedAfterDrop else { return }
        fileDragActive = false
        if keepExpandedAfterDrop {
            keepExpandedAfterDrop = false
            return
        }
        hoverExited()
    }

    /// Drop completed. Keep the expanded Shelf visible until the pointer leaves.
    public func fileDragDropped() {
        cancelHoverTimers()
        fileDragActive = false
        keepExpandedAfterDrop = true
        selectedModuleID = selectedModuleID ?? Self.shelfModuleID
        if !expanded {
            expand(pinned: false)
        }
    }

    func openSettings(present: () -> Void) {
        collapse()
        present()
    }

    public func collapse() {
        cancelHoverTimers()
        tabDragPointerExited = nil
        fileDragActive = false
        fileDragSessionActive = false
        keepExpandedAfterDrop = false
        expanded = false
        pinnedOpen = false
    }

    private func expand(pinned: Bool) {
        onWillExpand?()
        expanded = true
        pinnedOpen = pinned
    }

    private func cancelHoverTimers() {
        hoverEnterWorkItem?.cancel()
        hoverEnterWorkItem = nil
        hoverExitWorkItem?.cancel()
        hoverExitWorkItem = nil
    }
}
