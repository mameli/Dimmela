import Foundation

/// Platform-independent modifier flags for keyboard shortcut filtering.
public struct ShortcutModifiers: OptionSet, Equatable, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let fn = ShortcutModifiers(rawValue: 1 << 0)
    public static let command = ShortcutModifiers(rawValue: 1 << 1)
    public static let control = ShortcutModifiers(rawValue: 1 << 2)
    public static let option = ShortcutModifiers(rawValue: 1 << 3)
    public static let shift = ShortcutModifiers(rawValue: 1 << 4)

    /// Modifiers that belong to application shortcuts (⌘, ⌃, ⌥).
    public var hasAppModifiers: Bool {
        !isDisjoint(with: [.command, .control, .option])
    }
}

/// Keyboard events fed to `ShortcutEventFilter`.
public enum ShortcutKeyEvent: Equatable, Sendable {
    case keyDown(keyCode: Int64, flags: ShortcutModifiers, isRepeat: Bool, timestamp: TimeInterval)
    case keyUp(keyCode: Int64, flags: ShortcutModifiers, timestamp: TimeInterval)
    case flagsChanged(flags: ShortcutModifiers)
}

/// Actions emitted by `ShortcutEventFilter` when an event belongs to Dimmela.
public enum ShortcutAction: Equatable, Sendable {
    case shortcutDown(TimeInterval)
    case shortcutUp(TimeInterval)
    case escape
    case digit(Int)
    case shift
    case arrow(Int)
    case confirmReturn
}

/// Pure, testable filter that decides which keyboard events Dimmela swallows and which pass through
/// to the frontmost app. Leaves modified shortcuts (⌘, ⌃, ⌥, and modified ⇧ chords) untouched while
/// keeping key repeats and releases consistent with their originating key press.
public struct ShortcutEventFilter: Sendable {
    public static let space: Int64 = 49
    public static let escape: Int64 = 53
    public static let arrows: [Int64: Int] = [126: -1, 125: 1]
    /// Return and the keypad's Enter.
    public static let returns: Set<Int64> = [36, 76]
    /// The digit keys of the top row, by key code (the same position on every layout).
    public static let digits: [Int64: Int] = [
        29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
    ]

    private var spaceHeld = false
    private var escapeHeld = false
    private var digitsHeld: Set<Int64> = []
    private var listKeysHeld: Set<Int64> = []
    private var isShiftDown = false
    /// True while Shift was pressed alone (with optional fn) and no other key or app modifier has
    /// occurred before Shift is released.
    private var shiftTapPending = false

    public init() {}

    public struct Capabilities: Sendable {
        public var capturesEscape: Bool
        public var capturesDigits: Bool
        public var capturesModeListKeys: Bool

        public init(
            capturesEscape: Bool = false,
            capturesDigits: Bool = false,
            capturesModeListKeys: Bool = false
        ) {
            self.capturesEscape = capturesEscape
            self.capturesDigits = capturesDigits
            self.capturesModeListKeys = capturesModeListKeys
        }
    }

    public struct Outcome: Equatable, Sendable {
        public let swallow: Bool
        public let action: ShortcutAction?

        public init(swallow: Bool, action: ShortcutAction? = nil) {
            self.swallow = swallow
            self.action = action
        }
    }

    public mutating func handle(_ event: ShortcutKeyEvent, capabilities: Capabilities) -> Outcome {
        switch event {
        case .keyDown(let code, let flags, let isRepeat, let timestamp):
            // Any non-repeat key press while Shift is held (other than the held space shortcut)
            // means Shift is being used as a modifier chord (e.g. Shift+A or Shift+1), not a bare Shift tap.
            if isShiftDown && !(code == Self.space && spaceHeld && isRepeat) {
                shiftTapPending = false
            }

            if code == Self.space {
                if spaceHeld { return Outcome(swallow: true) }
                guard flags.contains(.fn), !flags.hasAppModifiers else { return Outcome(swallow: false) }
                spaceHeld = true
                return Outcome(swallow: true, action: .shortcutDown(timestamp))
            }

            if code == Self.escape {
                if escapeHeld { return Outcome(swallow: true) }
                guard !flags.hasAppModifiers, !flags.contains(.shift), capabilities.capturesEscape else {
                    return Outcome(swallow: false)
                }
                escapeHeld = true
                return Outcome(swallow: true, action: .escape)
            }

            if let digit = Self.digits[code] {
                if digitsHeld.contains(code) { return Outcome(swallow: true) }
                guard !flags.hasAppModifiers, !flags.contains(.shift), capabilities.capturesDigits else {
                    return Outcome(swallow: false)
                }
                digitsHeld.insert(code)
                return Outcome(swallow: true, action: .digit(digit))
            }

            if let offset = Self.arrows[code] {
                if listKeysHeld.contains(code) {
                    return Outcome(swallow: true, action: .arrow(offset))
                }
                guard !flags.hasAppModifiers, !flags.contains(.shift), capabilities.capturesModeListKeys else {
                    return Outcome(swallow: false)
                }
                listKeysHeld.insert(code)
                return Outcome(swallow: true, action: .arrow(offset))
            }

            if Self.returns.contains(code) {
                if listKeysHeld.contains(code) {
                    return Outcome(swallow: true)
                }
                guard !flags.hasAppModifiers, !flags.contains(.shift), capabilities.capturesModeListKeys else {
                    return Outcome(swallow: false)
                }
                listKeysHeld.insert(code)
                return Outcome(swallow: true, action: isRepeat ? nil : .confirmReturn)
            }

            return Outcome(swallow: false)

        case .keyUp(let code, _, let timestamp):
            if code == Self.space, spaceHeld {
                spaceHeld = false
                return Outcome(swallow: true, action: .shortcutUp(timestamp))
            }
            if code == Self.escape, escapeHeld {
                escapeHeld = false
                return Outcome(swallow: true)
            }
            if digitsHeld.remove(code) != nil {
                return Outcome(swallow: true)
            }
            if listKeysHeld.remove(code) != nil {
                return Outcome(swallow: true)
            }
            return Outcome(swallow: false)

        case .flagsChanged(let flags):
            let shift = flags.contains(.shift)
            if flags.hasAppModifiers {
                shiftTapPending = false
            }
            var action: ShortcutAction?
            if shift && !isShiftDown {
                // Only arm a bare Shift tap if no app modifier (⌘, ⌃, ⌥) is held.
                shiftTapPending = !flags.hasAppModifiers
            } else if !shift && isShiftDown {
                if shiftTapPending && !flags.hasAppModifiers {
                    action = .shift
                }
                shiftTapPending = false
            }
            isShiftDown = shift
            return Outcome(swallow: false, action: action)
        }
    }
}
