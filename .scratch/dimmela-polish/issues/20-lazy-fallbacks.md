# 20: Prepare each Fallback only when needed

**What to build:** A successful first Provider should not make the user wait for unused Fallbacks or prompt for their Keychain access. Prepare a Fallback only when its turn arrives.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Preserve the chosen Provider profile and ordered Fallback choices for each Post-processing run, including Reprocess.
- [x] Success on the first profile performs no client setup or Keychain reads for later profiles. Retry reuses the current client.
- [x] After failure, prepare only the next eligible profile. A setup error follows the existing Fallback rules; cancellation or an exhausted budget starts no additional setup.
- [x] Test setup order and counts with observable fake clients for first success, Retry, setup failure, cancellation and budget expiry.
