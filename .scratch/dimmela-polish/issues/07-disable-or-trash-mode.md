# 07: Distinguish disabling a Mode from trashing its source

**What to build:** Let the user stop using a Mode without touching its files. Make it unmistakable when Move to Trash affects an entire skill folder rather than a single prompt file.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Disabling removes the Mode from enabled choices and clears it as Default Mode if necessary, leaving its source available to enable again.
- [x] The destructive action and confirmation identify the exact file or folder and its path. For a skill, explicitly include all folder contents in the warning.
- [x] Cancel changes nothing. A failed move reports the error without disabling the Mode. A successful move updates Settings and the Mode list.
- [x] Verify both source types using disposable fixtures, including a skill with references and an unrelated sibling.
