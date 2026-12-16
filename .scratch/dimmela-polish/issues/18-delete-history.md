# 18: Remove one Dictation or clear History from the History window

**What to build:** Let the user explicitly remove the selected Dictation or clear History, including the associated audio, with a clear confirmation before either action.

**Blocked by:** 17: Review and replay a Dictation in a History window

**Status:** resolved

- [x] Confirm the exact entry or number of entries and explain what happens to audio. Cancel and Esc leave everything unchanged.
- [x] Stop affected playback, remove only the confirmed entries and their audio, and update the window, menu and last-Dictation actions consistently across restarts.
- [x] Do not touch the Post-processing log or a newer Dictation arriving after confirmation was presented. Report failures and keep remaining entries accessible.
- [x] Test single and bulk removal, cancellation, partial failure, concurrent arrival and restart using disposable History data only.
