# 15: Save History without blocking the next Dictation

**What to build:** Let users start another Dictation while the previous one is being saved. A failed or interrupted save must not masquerade as a complete History entry.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Keep audio conversion and disk writes off the UI path. Slow storage does not hold up a new Hold or Lock.
- [x] Publish complete entries in Dictation order, including after restart. Incomplete writes do not displace good entries or silently destroy recoverable data.
- [x] Report save and rotation failures without losing the already delivered text. Preserve the existing retention limit and exclude cancelled Dictations.
- [x] Test delayed and failed writes, interruption between audio and metadata, rapid consecutive Dictations, restart and rotation using temporary storage.
