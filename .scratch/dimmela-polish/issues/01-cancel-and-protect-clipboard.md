# 01: Honour Esc and preserve clipboard changes before paste

**What to build:** Let the user cancel a Dictation until Dimmela sends the paste keystroke. Never paste or overwrite something the user copied while Dimmela was preparing the paste.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Esc during the pre-paste wait sends no keystroke, adds no History entry and restores the original clipboard only if Dimmela still owns it.
- [x] A new copy before the keystroke stops the paste, keeps the new clipboard and tells the user how to recover the Dictation. A copy after the keystroke also survives delayed restoration.
- [x] A normal paste restores the original clipboard items and formats. Once the keystroke is sent, the UI no longer offers cancellation of that paste.
- [x] Deterministic tests cover both waits, cancellation followed by a new Dictation and the normal path. Check a real paste on macOS.
