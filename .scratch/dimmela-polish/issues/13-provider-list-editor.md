# 13: Separate the Provider profile list from its editor

**What to build:** Make the active Provider profile and effective Fallback order visible at a glance. Open a profile for editing without implicitly changing which profile handles Dictations.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Show the active profile and numbered Fallbacks in the order actually attempted, excluding the active profile from the Fallback numbering.
- [x] Open a profile and return to the list using keyboard or pointer. Opening or editing an inactive profile does not activate it.
- [x] Keep add, remove, reorder, explicit activation, Test Connection, advanced options and the Post-processing log reachable for both HTTP and CLI configurations as applicable.
- [x] Verify empty, single and mixed profile lists, keyboard navigation, reordered Fallbacks and selection after reopening Settings.
