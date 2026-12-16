# 16: Choose whether History keeps text and audio

**What to build:** Let users turn History off, keep text without audio or retain both, and choose a limit of 5, 10, 25 or 50 Dictations. Keep the existing default of five with audio.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Explain what each setting affects and distinguish History from the optional Post-processing log. Preferences survive restart.
- [x] With History off, new Dictations still paste but create no History data. Text-only entries support copy and Reprocess without writing audio.
- [x] Turning off History or audio does not erase existing entries or recordings. Reducing the limit never silently deletes prior data; explain and confirm any retroactive removal before applying it.
- [x] Test all retention modes, transitions, normal rotation, existing entries, restart and cancellation with temporary data.
