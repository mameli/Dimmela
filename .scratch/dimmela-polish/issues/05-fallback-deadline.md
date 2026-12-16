# 05: Bound Post-processing with Fallbacks to 20 seconds

**What to build:** When a Fallback follows the selected Provider profile, give the entire Post-processing chain 20 seconds. At the deadline use the Transcript instead of waiting for an already running request.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Count setup, requests, Retry waits and Fallbacks against one deadline. Keep the shorter per-attempt timeout where another profile follows.
- [x] At expiry cancel outstanding work, stop scheduling attempts and deliver the Transcript once. A late HTTP or CLI answer cannot replace it. Esc still cancels without pasting.
- [x] Preserve single-profile behaviour and successful responses within budget. Explain both cases consistently in Settings.
- [x] Use controlled time to test a slow last profile, a Retry crossing the deadline, a late result, cancellation and a chain without Fallbacks.
