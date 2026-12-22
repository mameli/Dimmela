# Changelog

## 0.4.3

- **Shared `TranscriptCore` 0.1.1**: extracted `AgentCLI`, `AgentCLIRunner`, `ChatClient`, `ExtraParameters`, `ProviderEndpoint`, `ReasoningEffort`, and `Vocabulary` into the shared `TranscriptCore` package while keeping Dimmela's interactive defaults (`RetryPolicy.interactive`, 30-second agent timeout, and `--retries 0` on Mu so Retries and Fallbacks stay within Dimmela's budget).
- **Tighter Vocabulary prompts**: Post-processing now uses the unified Vocabulary prompt rules, capping displayed variants per term to 3 (all variants are still corrected locally) and telling models not to introduce terms nobody said.
- **Neutral provider error messages**: HTTP and local-server error messages now use `TranscriptCore`'s shared wording (including explicit HTTP 402 payment-required errors).

## 0.4.2

- **Mu (`mu-harness`) 0.1.9 integration**: new Mu profiles default to *Low* reasoning (preventing errors on models that reject `"none"`), Dimmela reads per-model `reasoning_efforts` from `mu models --json`, forwards `--timeout` with `--retries 0` so Retries and Fallbacks stay within Dimmela's budget, logs `cached_tokens` and the resolved/upstream `model`, and simplifies the sign-in hint to `mu auth login <provider>`.
- **FluidAudio 0.18.8**: Cohere Transcribe 2.0 cross-attention cache (`v5`) and INT8 Nano decoder (existing `v3` downloads keep working via automatic fallback), lower alignment memory footprint, faster Parakeet Unified decoding with tail punctuation fixes, and fewer false custom-vocabulary insertions.
- **Sparkle 2.11.0**: security fixes for package-based updates, sandboxed update paths, and user-initiated links, plus app activation when checking for updates from the menu bar.

## 0.4.1

- **Mu (`mu-harness`) provider support**: added Mu as a coding-agent CLI Provider in Settings › Post-processing, running hermetically with `--no-tools`, `--no-session`, `--no-config`, and `--jsonl`.
- **Complete Agent CLI logging**: Agent CLI profiles now pass their Reasoning level through to `ChatClient`, log `reasoning` in `Dimmela.log`, and record both `agent` and `reasoning` in `post-processing.jsonl`.
- **Clickable *Advanced* headers**: clicking anywhere on the *Advanced* section header in Settings › Post-processing now expands or collapses it, not just the chevron.

## 0.4.0

Safer pasting and cancellation, a History window with audio playback and retention controls, per-app Default Modes, and clearer overlay and Settings.

- **Safer pasting and cancellation**:
  - Pressing `Esc` during the pre-paste pause cancels cleanly without sending `⌘V`, writing to History, or clobbering the clipboard.
  - If you copy something new before `⌘V` fires, or switch/relaunch the target app during Dictation, Dimmela skips pasting, preserves your clipboard, and offers **Copy Undelivered Result** in the menu bar even when notifications are off.
  - Clicking **Reprocess** on a failure notification now targets that exact Dictation by ID rather than the newest entry.
  - Modified shortcuts (`⌘1`, `⌃`, `⌥`, and `⇧` chords) pass through to the frontmost app during a Dictation instead of changing Modes or toggling the Mode list.
- **Per-app Default Mode**: assign a Default Mode (or *Transcript only*) per application in Settings › Modes › **Default Mode by App**, with one-click picking from running apps or `/Applications`.
- **History window and data controls**:
  - New **History** window (from the menu bar) to compare Transcript and final text, copy either, play saved audio, reprocess any entry with an enabled Mode, and delete one entry or clear History with confirmation.
  - Choose History retention in Settings › General (*Text and audio*, *Text only*, or *Off*; limit 5, 10, 25, or 50 Dictations) without silently deleting prior entries.
  - History audio encoding and disk writes now run atomically off the main thread so a slow disk never delays the next Dictation.
- **Clearer overlay and menu bar**:
  - Compact overlay pill showing a lock icon during Lock, elapsed recording time (`MM:SS` / `H:MM:SS`), and distinct processing states (*Transcribing…*, *Post-processing…*, *Retry X/Y*, and Fallback profile name).
  - Switch the Default Mode directly from the menu bar.
- **Refined Settings**:
  - **Post-processing**: separated the Provider profile list (showing *In use* and numbered *Fallback 1, 2…* order) from the profile editor, added confirmation before removing a profile and its Keychain key, and tied **Test Connection** results (with elapsed time) to the exact tested settings.
  - **Modes**: numbered Mode digits (`1–9`) beside enabled Modes, explicit *Disable Mode* separated from *Move Prompt File / Skill Folder to Trash…* with full path warnings.
  - **Transcription**: grouped model deletion and re-download under *Manage Storage…* and clarified local audio vs optional remote Post-processing.
- **Performance and timeouts**:
  - Post-processing chains with Fallbacks now enforce a hard 20-second overall deadline (cancelling in-flight requests and Retries) and lazily initialize each Fallback only if needed.
  - Vocabulary is read once per Dictation and reuses its compiled matcher when the file is unchanged.

## 0.3.2

FluidAudio 0.18.7: flat memory across Dictations with Cohere Transcribe 2.0 Nano, lower CPU usage, and fixes for Cohere and Parakeet.

- **FluidAudio 0.18.7**:
  - **Cohere Transcribe 2.0 Nano**: repeated Dictations keep a flat memory footprint instead of growing over time, KV caches stay in ping-pong IOSurface buffers (about 30% less CPU time on long audio), and newly downloaded 2.0 models use the fixed export that avoids garbled output on some Neural Engines (such as M2 Pro on macOS 15.6). Word timestamp heads are kept off since Dimmela does not need them.
  - **Parakeet**: improved seam-gap repair so utterances near chunk boundaries are less likely to be dropped.

## 0.3.1

Faster, reliable Fallback when the active provider times out.

- **Fallback on timeout**: a profile that has a Fallback after it now times out after 15 seconds instead of 30 (including slow-dripping responses), so the Fallback actually starts within the 20-second budget instead of being skipped and pasting the raw Transcript. The last profile in the chain, or a single profile with no Fallback, keeps the 30-second timeout.

## 0.3.0

Cohere Transcribe 2.0 Nano as the default speech model, Antigravity as a coding agent, and faster, clearer Settings.

- **Cohere Transcribe 2.0 Nano** (556 MB, through FluidAudio 0.18.6): the new default speech model for new installs. It detects the language automatically across 14 languages (including Italian and English) and drops fillers and repetitions. Macs that already have Parakeet v3 downloaded keep it until switched in Settings › Transcription; interrupted downloads now resume instead of starting over.
- **Antigravity (`agy`)** in Settings › Post-processing › **+**: use your Google plan like the other coding agents, in an isolated home with no tools and none of your Antigravity settings.
- **Faster agent CLI model menus**: Settings opens with the last cached model list while refreshing in the background in parallel with the CLI check, pre-warms other agent profiles, and shows a spinner on first load.
- **Claude Code** offers `claude-fable-5-2` in its model list; **GitHub Copilot** now detects when it is signed out from its settings file.
- **Clearer errors**: a local server that is not running names Ollama, LM Studio or llama.cpp by port and says Dimmela does not install it; an agent CLI that fails shows its own error line (skipping `--help` hints) and tells you to update it and Dimmela when it does not know an option.
- **Settings and welcome tour**: pasting an API key and clicking *Test Connection* or *Use for Post-processing* saves it automatically; the welcome tour's Modes step discovers signed-in coding agents and offers each with one click, and adds a *Skip* button after setup.

## 0.2.2

Faster Dictations with Pi, and an overlay that goes away sooner.

- **Faster with Pi**: a Pi profile with no reasoning level now runs with thinking off, instead of the level in Pi's own settings (often High for coding), which made each Dictation wait 4–7 seconds for reasoning it did not need: about 1.5 seconds now. Settings shows Off for it.
- The overlay goes away as soon as the text is pasted, about 0.3 seconds sooner: the clipboard gets back what it held a moment later, unless something was copied meanwhile.

## 0.2.1

A lighter Dimmela, with more Modes and a smaller speech model to choose.

- **Four more built-in Modes**: *Email*, *Prompt* (an instruction for an AI assistant), *Shorter* and *Bullets*, next to Clean and Markdown. A new install gets them at its first launch; a Dimmela already set up keeps the Modes it has, and their [prompts](DimmelaCore/Sources/DimmelaCore/BuiltInModes.swift) can be copied from the source.
- **Parakeet Redux** in Settings › Transcription: the same languages in a download of 220 MB, against 490 (v3) and 632 (Ultra). A little less accurate on English; the first time it is prepared it takes several minutes.
- **A lighter menu**: *Default Mode* and *Provider* are only in Settings (the Mode chosen during a Dictation is still remembered), and *Copy Last*, *Reprocess Last* and *Reprocess Last With* have shorter names.
- Settings › Post-processing › **+** offers OpenRouter and Ollama; OpenAI, Mistral and LM Studio are still added with *New Profile* and their address.
- A *Support* section in *Settings › About*, with *Support Dimmela…*: an optional payment that supports Dimmela, in place of the Buy Me a Coffee note. The app is free and the same without it.
- *Settings › About* no longer links the prompts in `dimmela-config`, which are personal.

## 0.2.0

- **Provider profiles**: keep several providers, each with its own key, and switch between them from the menu. A busy provider is asked again; if it still fails, the profiles marked **Fallback** are tried in order, and after 20 seconds the Transcript is pasted.
- **Your coding agent as the provider**: Claude Code, Codex, GitHub Copilot, OpenCode or Pi, with the plan you already pay for and no key in Dimmela. Each run uses none of your agent's settings and keeps nothing.
- **Built-in Modes**: Clean and Markdown, two prompts to start with, in `~/.dimmela/modes` to edit as your own.
- **Copy Last Dictation** and **Reprocess Last Dictation** in the menu, also with another Mode; the notification of a failed Post-processing has a **Reprocess** button.
- **Parakeet Ultra**, a larger speech model, in Settings › Transcription.
- **A new welcome tour**, with a test Dictation, and a card to drag Dimmela into System Settings' Accessibility list.
- Settings: **About** with updates and **Report a Problem**; Reasoning, Extra parameters and the Post-processing log under **Advanced**; **Edit With** and **Move to Trash** for each Mode.
- A shorter menu: History, Copy, Reprocess, Default Mode, Settings.
- **Updates itself**: when a new version is out, *Dimmela … is available…* in the menu installs it and opens Dimmela again, never in the middle of a Dictation. This is the last version to install by hand.
- Installed from a disk image: drag Dimmela into Applications.
