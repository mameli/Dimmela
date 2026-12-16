# 14: Keep Test Connection results tied to the tested settings

**What to build:** Show how long Test Connection took and never present an old result as evidence that the current Provider profile works.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Display elapsed time beside the outcome of a completed test and distinguish testing, success and failure without relying on colour.
- [x] Changing the profile, endpoint, model, key, reasoning, CLI options or Extra parameters invalidates the relevant result.
- [x] A test finishing after edits, profile removal or a newer test cannot overwrite current feedback or leave the editor busy.
- [x] Test delayed success and failure across edits and profile switches, including a second test completing first.
