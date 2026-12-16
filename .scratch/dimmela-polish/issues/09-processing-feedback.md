# 09: Show what Dimmela is doing during processing

**What to build:** Distinguish local transcription from waiting for a Provider in both the menu and overlay. Show which Fallback is working and when a Retry is underway.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] A Dictation without a Mode never displays Post-processing. With a Mode, the status changes when local transcription gives way to Post-processing.
- [x] Show the current attempt and total during a Retry and identify the Fallback when switching profiles. Reset attempt counts for the new profile.
- [x] Success, failure and Esc clear the status. Late events from an earlier Dictation do not affect a newer one.
- [x] Test the state transitions and verify both surfaces remain understandable with Reduce Motion, long names and no animation.
