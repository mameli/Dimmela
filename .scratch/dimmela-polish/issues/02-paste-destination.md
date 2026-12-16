# 02: Keep a Dictation out of the wrong app

**What to build:** Remember the frontmost app when a Hold or Lock starts. If the intended app is no longer frontmost at paste time, keep the result available to copy without taking focus or typing into another app.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Check the running app's identity immediately before sending the paste, including after any wait. A quit and relaunch does not count as the original instance.
- [x] If the destination changed or cannot be verified, send no keystroke, preserve unrelated clipboard contents and offer a clear way to copy the result even with notifications off.
- [x] A Dictation ending in the original app still pastes normally. Esc does not offer a cancelled result.
- [x] Test unchanged, switched, missing and relaunched destinations, including a switch during Post-processing and one just before paste.
