import AppKit
import ApplicationServices
import DimmelaCore

private let logger = AppLog(category: "shortcut")

/// Watches the keyboard for the Dictation shortcut, `fn+space`, and while a Dictation is in
/// progress for `Esc`, the digits, `shift`, the arrows and `Return`, through
/// a CGEventTap: Carbon hot keys cannot see `fn` or the key release. The shortcut's own key
/// events are swallowed so no space reaches the frontmost app. Needs Accessibility, which the
/// paste needs anyway.
@MainActor
final class ShortcutMonitor {
    /// Time in seconds since boot.
    var onDown: (_ time: TimeInterval) -> Void = { _ in }
    var onUp: (_ time: TimeInterval) -> Void = { _ in }
    var onEscape: () -> Void = {}
    /// Whether `Esc` cancels a Dictation now; otherwise it goes to the frontmost app.
    var capturesEscape: () -> Bool = { false }
    var onDigit: (Int) -> Void = { _ in }
    /// Whether the digit keys choose a Mode now; otherwise they go to the frontmost app.
    var capturesDigits: () -> Bool = { false }
    /// Bare `shift` tap (not part of a modified shortcut).
    var onShift: () -> Void = {}
    /// ↑ is -1, ↓ is +1.
    var onArrow: (_ offset: Int) -> Void = { _ in }
    var onReturn: () -> Void = {}
    /// Whether the arrows and `Return` move through the Mode list now.
    var capturesModeListKeys: () -> Bool = { false }

    private var tap: CFMachPort?
    private var filter = ShortcutEventFilter()

    /// Starts watching; false while Accessibility is not granted.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, monitor in
                // The tap is on the main run loop.
                let swallow = MainActor.assumeIsolated {
                    Unmanaged<ShortcutMonitor>.fromOpaque(monitor!).takeUnretainedValue().swallows(type, event)
                }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            logger.info("Event tap refused: Accessibility not granted yet")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        logger.info("Watching fn+space")
        return true
    }

    /// Whether the event is the shortcut's own and must not reach the frontmost app.
    private func swallows(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS turns a slow or interrupted tap off; turn it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .keyDown:
            let keyEvent = ShortcutKeyEvent.keyDown(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                flags: Self.modifiers(from: event.flags),
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                timestamp: Self.seconds(event)
            )
            return dispatch(keyEvent)
        case .keyUp:
            let keyEvent = ShortcutKeyEvent.keyUp(
                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                flags: Self.modifiers(from: event.flags),
                timestamp: Self.seconds(event)
            )
            return dispatch(keyEvent)
        case .flagsChanged:
            let keyEvent = ShortcutKeyEvent.flagsChanged(flags: Self.modifiers(from: event.flags))
            return dispatch(keyEvent)
        default:
            return false
        }
    }

    private func dispatch(_ keyEvent: ShortcutKeyEvent) -> Bool {
        let capabilities = ShortcutEventFilter.Capabilities(
            capturesEscape: capturesEscape(),
            capturesDigits: capturesDigits(),
            capturesModeListKeys: capturesModeListKeys()
        )
        let outcome = filter.handle(keyEvent, capabilities: capabilities)
        if let action = outcome.action {
            switch action {
            case .shortcutDown(let time): onDown(time)
            case .shortcutUp(let time): onUp(time)
            case .escape: onEscape()
            case .digit(let digit): onDigit(digit)
            case .shift: onShift()
            case .arrow(let offset): onArrow(offset)
            case .confirmReturn: onReturn()
            }
        }
        return outcome.swallow
    }

    private static func modifiers(from flags: CGEventFlags) -> ShortcutModifiers {
        var result: ShortcutModifiers = []
        if flags.contains(.maskSecondaryFn) { result.insert(.fn) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        return result
    }

    private static func seconds(_ event: CGEvent) -> TimeInterval {
        TimeInterval(event.timestamp) / 1_000_000_000
    }
}
