# 04: Leave modified shortcuts to the frontmost app

**What to build:** During a Dictation, let the user keep using app shortcuts without accidentally changing the Default Mode or operating the Mode list.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Command, Control and Option combinations with digits, arrows or Return pass through without changing the Mode or confirming a choice. Modified Shift combinations do not spuriously toggle the list.
- [x] Plain Mode digits, Shift, arrows and Return still work in Lock and while holding the Dictation shortcut, including when fn remains down.
- [x] Key repeats and releases follow the original key press even if modifiers change before release.
- [x] Test modifier sequences and key repeats; verify Command-1 switches tabs in a Mac app during Lock.
