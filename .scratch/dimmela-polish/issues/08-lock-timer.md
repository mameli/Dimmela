# 08: Show Lock and elapsed recording time in the overlay

**What to build:** Make it obvious when the microphone remains active after releasing the shortcut and how long the Dictation has been recording.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] The overlay distinguishes Hold from Lock without relying on colour. A short tap shows a lock indicator on release without restarting elapsed time.
- [x] Elapsed time starts at recording start, remains legible beyond an hour and does not obscure the Mode or audio meter.
- [x] Stop timing when recording ends or is cancelled. A new Dictation starts at zero and no timer runs while idle.
- [x] Test the Hold/Lock threshold, cancellation and consecutive Dictations. Check long Mode names and Reduce Motion on macOS.
