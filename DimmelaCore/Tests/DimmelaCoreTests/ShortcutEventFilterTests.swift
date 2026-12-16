import DimmelaCore
import Testing

@Suite("Shortcut event filter")
struct ShortcutEventFilterTests {
    private let recordingCaps = ShortcutEventFilter.Capabilities(
        capturesEscape: true,
        capturesDigits: true,
        capturesModeListKeys: false
    )
    private let listOpenCaps = ShortcutEventFilter.Capabilities(
        capturesEscape: true,
        capturesDigits: true,
        capturesModeListKeys: true
    )

    @Test("Command, Control, Option, and Shift digits pass through without changing Mode")
    func modifiedDigitsPassThrough() {
        var filter = ShortcutEventFilter()
        for flags: ShortcutModifiers in [.command, .control, .option, .shift, [.command, .shift]] {
            let down = filter.handle(.keyDown(keyCode: 18, flags: flags, isRepeat: false, timestamp: 1), capabilities: recordingCaps)
            let up = filter.handle(.keyUp(keyCode: 18, flags: flags, timestamp: 2), capabilities: recordingCaps)
            #expect(!down.swallow)
            #expect(down.action == nil)
            #expect(!up.swallow)
        }
    }

    @Test("plain digit works during Lock and while fn remains down")
    func plainDigitsWork() {
        var filter = ShortcutEventFilter()
        let down = filter.handle(.keyDown(keyCode: 18, flags: [.fn], isRepeat: false, timestamp: 1), capabilities: recordingCaps)
        let up = filter.handle(.keyUp(keyCode: 18, flags: [.fn], timestamp: 2), capabilities: recordingCaps)
        #expect(down == .init(swallow: true, action: .digit(1)))
        #expect(up == .init(swallow: true, action: nil))
    }

    @Test("key repeats and releases follow original press even if modifiers change before release")
    func repeatsAndReleasesFollowOrigin() {
        var filter = ShortcutEventFilter()
        let down = filter.handle(.keyDown(keyCode: 18, flags: [], isRepeat: false, timestamp: 1), capabilities: recordingCaps)
        #expect(down == .init(swallow: true, action: .digit(1)))

        // User holds Command while digit 1 is still down: repeat and release are still swallowed.
        let rep = filter.handle(.keyDown(keyCode: 18, flags: [.command], isRepeat: true, timestamp: 1.5), capabilities: recordingCaps)
        #expect(rep == .init(swallow: true, action: nil))

        let up = filter.handle(.keyUp(keyCode: 18, flags: [.command], timestamp: 2), capabilities: recordingCaps)
        #expect(up == .init(swallow: true, action: nil))
    }

    @Test("modified arrows and Return pass through even while Mode list is open")
    func modifiedListKeysPassThrough() {
        var filter = ShortcutEventFilter()
        for keyCode: Int64 in [125, 126, 36] {
            for flags: ShortcutModifiers in [.command, .control, .option, .shift] {
                let outcome = filter.handle(.keyDown(keyCode: keyCode, flags: flags, isRepeat: false, timestamp: 1), capabilities: listOpenCaps)
                #expect(!outcome.swallow)
                #expect(outcome.action == nil)
            }
        }
    }

    @Test("plain Shift tap toggles Mode list, while modified Shift chords do not")
    func shiftTapVsChord() {
        var filter = ShortcutEventFilter()

        // Bare Shift tap (with fn held) toggles Mode list on release.
        let down1 = filter.handle(.flagsChanged(flags: [.fn, .shift]), capabilities: recordingCaps)
        #expect(down1.action == nil)
        let up1 = filter.handle(.flagsChanged(flags: [.fn]), capabilities: recordingCaps)
        #expect(up1.action == .shift)

        // Command+Shift chord does not toggle.
        _ = filter.handle(.flagsChanged(flags: [.command]), capabilities: recordingCaps)
        _ = filter.handle(.flagsChanged(flags: [.command, .shift]), capabilities: recordingCaps)
        let upCmdShift = filter.handle(.flagsChanged(flags: [.command]), capabilities: recordingCaps)
        #expect(upCmdShift.action == nil)
        _ = filter.handle(.flagsChanged(flags: []), capabilities: recordingCaps)

        // Shift+A chord (Shift down, letter A, Shift up) does not toggle.
        _ = filter.handle(.flagsChanged(flags: [.shift]), capabilities: recordingCaps)
        _ = filter.handle(.keyDown(keyCode: 0, flags: [.shift], isRepeat: false, timestamp: 3), capabilities: recordingCaps)
        _ = filter.handle(.keyUp(keyCode: 0, flags: [.shift], timestamp: 3.1), capabilities: recordingCaps)
        let upShiftA = filter.handle(.flagsChanged(flags: []), capabilities: recordingCaps)
        #expect(upShiftA.action == nil)
    }
}
