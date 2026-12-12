# Changelog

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
