# 06: Confirm removal of a Provider profile

**What to build:** Before removing a Provider profile, show which profile will be removed and whether its saved Keychain key will also be deleted.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] The minus button opens a confirmation for the profile being edited, even when another profile is in use. Never display the key itself.
- [x] Cancel and Esc preserve the profile, key, selection and Fallback order.
- [x] Confirm removes only the named profile and its associated key. Surface deletion errors and keep the resulting selection clear, including when no profiles remain.
- [x] Verify active, inactive, last and CLI profiles, both confirmation outcomes and a Keychain failure using test data.
