import Carbon
import Foundation

public enum WindowControlAction: Equatable, Hashable, Sendable, CaseIterable {
    case moveToNextDisplay
    case forceSixteenNine
    case center
    case snapLeftHalf
    case snapRightHalf
    case fillVisibleFrame

    public var settingsTitle: String {
        switch self {
        case .moveToNextDisplay: return "Move to Next Display"
        case .forceSixteenNine: return "Resize to 16:9"
        case .center: return "Center Window"
        case .snapLeftHalf: return "Snap to Left Half"
        case .snapRightHalf: return "Snap to Right Half"
        case .fillVisibleFrame: return "Fill Visible Frame"
        }
    }

    public var overviewTitle: String {
        switch self {
        case .moveToNextDisplay: return "Move to next display"
        case .forceSixteenNine: return "Force 16:9"
        case .center: return "Center on display"
        case .snapLeftHalf: return "Snap to left half"
        case .snapRightHalf: return "Snap to right half"
        case .fillVisibleFrame: return "Fill visible frame"
        }
    }
}

public struct WindowControlShortcutSet: Codable, Equatable, Sendable {
    public var moveToNextDisplay: KeyboardShortcut
    public var forceSixteenNine: KeyboardShortcut
    public var center: KeyboardShortcut
    public var snapLeftHalf: KeyboardShortcut
    public var snapRightHalf: KeyboardShortcut
    public var fillVisibleFrame: KeyboardShortcut

    public static let defaults = WindowControlShortcutSet(
        moveToNextDisplay: KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_M),
            modifiers: UInt32(controlKey | optionKey)
        ),
        forceSixteenNine: KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_F),
            modifiers: UInt32(controlKey | optionKey)
        ),
        center: KeyboardShortcut(
            keyCode: UInt32(kVK_ANSI_C),
            modifiers: UInt32(controlKey | optionKey)
        ),
        snapLeftHalf: KeyboardShortcut(
            keyCode: UInt32(kVK_LeftArrow),
            modifiers: UInt32(controlKey | optionKey)
        ),
        snapRightHalf: KeyboardShortcut(
            keyCode: UInt32(kVK_RightArrow),
            modifiers: UInt32(controlKey | optionKey)
        ),
        fillVisibleFrame: KeyboardShortcut(
            keyCode: UInt32(kVK_UpArrow),
            modifiers: UInt32(controlKey | optionKey)
        )
    )

    public init(
        moveToNextDisplay: KeyboardShortcut,
        forceSixteenNine: KeyboardShortcut,
        center: KeyboardShortcut,
        snapLeftHalf: KeyboardShortcut,
        snapRightHalf: KeyboardShortcut,
        fillVisibleFrame: KeyboardShortcut
    ) {
        self.moveToNextDisplay = moveToNextDisplay
        self.forceSixteenNine = forceSixteenNine
        self.center = center
        self.snapLeftHalf = snapLeftHalf
        self.snapRightHalf = snapRightHalf
        self.fillVisibleFrame = fillVisibleFrame
    }

    private enum CodingKeys: String, CodingKey {
        case moveToNextDisplay
        case forceSixteenNine
        case center
        case snapLeftHalf
        case snapRightHalf
        case fillVisibleFrame
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.defaults
        moveToNextDisplay = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .moveToNextDisplay
        ) ?? fallback.moveToNextDisplay
        forceSixteenNine = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .forceSixteenNine
        ) ?? fallback.forceSixteenNine
        center = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .center
        ) ?? fallback.center
        snapLeftHalf = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .snapLeftHalf
        ) ?? fallback.snapLeftHalf
        snapRightHalf = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .snapRightHalf
        ) ?? fallback.snapRightHalf
        fillVisibleFrame = try container.decodeIfPresent(
            KeyboardShortcut.self,
            forKey: .fillVisibleFrame
        ) ?? fallback.fillVisibleFrame
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(moveToNextDisplay, forKey: .moveToNextDisplay)
        try container.encode(forceSixteenNine, forKey: .forceSixteenNine)
        try container.encode(center, forKey: .center)
        try container.encode(snapLeftHalf, forKey: .snapLeftHalf)
        try container.encode(snapRightHalf, forKey: .snapRightHalf)
        try container.encode(fillVisibleFrame, forKey: .fillVisibleFrame)
    }

    public subscript(_ action: WindowControlAction) -> KeyboardShortcut {
        get {
            switch action {
            case .moveToNextDisplay: return moveToNextDisplay
            case .forceSixteenNine: return forceSixteenNine
            case .center: return center
            case .snapLeftHalf: return snapLeftHalf
            case .snapRightHalf: return snapRightHalf
            case .fillVisibleFrame: return fillVisibleFrame
            }
        }
        set {
            switch action {
            case .moveToNextDisplay: moveToNextDisplay = newValue
            case .forceSixteenNine: forceSixteenNine = newValue
            case .center: center = newValue
            case .snapLeftHalf: snapLeftHalf = newValue
            case .snapRightHalf: snapRightHalf = newValue
            case .fillVisibleFrame: fillVisibleFrame = newValue
            }
        }
    }

    public var compactLabel: String {
        WindowControlAction.allCases.map { self[$0].displayString }.joined(separator: "  ")
    }

    public func sanitized() -> WindowControlShortcutSet {
        var result = self
        for action in WindowControlAction.allCases where !result[action].isValid {
            result[action] = Self.defaults[action]
        }
        if result.hasInternalConflict || result.hasReservedConflict {
            return .defaults
        }
        return result
    }

    public var hasInternalConflict: Bool {
        let values = WindowControlAction.allCases.map { self[$0] }
        return Set(values).count != values.count
    }

    public var hasReservedConflict: Bool {
        WindowControlAction.allCases.contains { MorganizerReservedShortcut.title(for: self[$0]) != nil }
    }
}

public enum WindowControlShortcutConflict {
    public static func message(
        for shortcut: KeyboardShortcut,
        assigning action: WindowControlAction,
        in set: WindowControlShortcutSet
    ) -> String? {
        guard shortcut.isValid else {
            return "Use Control, Option, or Command."
        }
        if let reserved = MorganizerReservedShortcut.title(for: shortcut) {
            return "Already used by \(reserved)."
        }
        for other in WindowControlAction.allCases where other != action {
            if set[other] == shortcut {
                return "Already used by \(other.settingsTitle)."
            }
        }
        return nil
    }
}

public struct WindowControlShortcutStore {
    public static let defaultsKey = "se.golife.morganizer.module.window-control.shortcuts"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> WindowControlShortcutSet {
        guard let data = defaults.data(forKey: Self.defaultsKey) else {
            return .defaults
        }
        guard let decoded = try? JSONDecoder().decode(WindowControlShortcutSet.self, from: data) else {
            return .defaults
        }
        return decoded.sanitized()
    }

    public func save(_ shortcuts: WindowControlShortcutSet) {
        guard let data = try? JSONEncoder().encode(shortcuts) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public func reset() {
        save(.defaults)
    }
}
