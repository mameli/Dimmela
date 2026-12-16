# 19: Use one Vocabulary snapshot per Dictation

**What to build:** Use the same Vocabulary for Transcript correction and the Provider request. Pick up edits by the next Dictation without repeatedly parsing unchanged terms or compiling the same matching expression.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Read one consistent snapshot for a Dictation and reuse the prepared matcher and prompt block when the content is unchanged.
- [x] Edits, atomic file replacement and removal take effect on the next Dictation. Reprocess uses the current Vocabulary. Report unreadable input without silently substituting outdated terms.
- [x] Preserve whole-word matching, case handling, longest-match precedence and the existing Provider prompt content.
- [x] Test edits between correction and Post-processing and between consecutive Dictations. Verify repeated unchanged Dictations avoid recompilation with a representative Vocabulary.
