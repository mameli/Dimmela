# 17: Review and replay a Dictation in a History window

**What to build:** Open History from the menu to compare the Transcript with the final text, copy either, play available audio or run Post-processing again with an enabled Mode.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Keep the existing quick menu actions. Show newest entries first with time, Mode when present and enough text to identify each Dictation.
- [x] The selected entry offers copy and Reprocess actions for that entry, not the newest one. Reprocessing copies the new result without adding a duplicate entry.
- [x] Offer playback only where audio is available. Stop playback when switching entries or closing the window and handle missing or unreadable audio without losing text actions.
- [x] Check empty History, identical and different texts, keyboard navigation, absent audio and a new Dictation arriving while an older entry is selected.
