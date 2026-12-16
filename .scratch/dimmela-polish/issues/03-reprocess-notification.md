# 03: Reprocess the Dictation named by the failure notification

**What to build:** Reprocess on a failure notification must act on the Dictation that failed, even if other Dictations have finished since then.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Associate the action with the failed Dictation's identifier, not its position in History. Do not put its Transcript in notification metadata.
- [x] With A failed and B newer, the action for A uses A's Transcript and original Mode and copies the result without creating another History entry.
- [x] If the entry or Mode is unavailable, explain why and send no other Transcript. The menu's Reprocess Last still targets the newest entry.
- [x] Test multiple outstanding notifications, a restart, an expired entry and a notification without an identifier.
