# Dimmela

Personal macOS menu-bar app for dictation: speak, Dimmela transcribes locally and pastes the text into the app you are using, optionally rewritten by an LLM. A native, lightweight alternative to Handy.

## Language

### Dictation

**Dictation** (`Dictation`):
One cycle from the start of recording to the text pasted in the frontmost app. Everything else revolves around it.
_Avoid_: recording, session, take

**Hold** (`Hold`):
A Dictation that lasts as long as the shortcut is held down and ends on release.
_Avoid_: push-to-talk (in code), PTT

**Lock** (`Lock`):
A Dictation started with a short tap of the shortcut: it keeps recording hands-free until the next tap.
_Avoid_: toggle, hands-free mode

### Text

**Transcript** (`Transcript`):
The raw text that the local speech model produces from a Dictation, before any Post-processing.
_Avoid_: transcription (for the text), raw text

**Post-processing** (`PostProcessing`):
The optional step that sends the Transcript to an LLM together with a Mode and replaces it with the LLM's answer.
_Avoid_: AI processing, rewrite, enhancement

**Provider** (`Provider`):
The OpenAI-compatible server that Post-processing calls: address, model, how much the model reasons and any Extra parameters.
_Avoid_: backend, API, vendor

**Provider profile** (`ProviderProfile`):
A named Provider set up in Settings, with its API key in the Keychain. The user keeps as many as they like, in their own order, and Post-processing uses the selected one. A profile can instead run a coding agent's CLI the user installed and signed in to (`AgentCLI`): no key, their plan pays; it is a Provider like the others, with no term of its own (ADR 0005).
_Avoid_: preset (that is a ready-made starting point for a profile), account

**Fallback** (`isFallback`):
A Provider profile marked to be tried, in the list's order, when the profile in use still fails after its Retries (or does not answer within 15 seconds when a fallback follows). Only within 20 seconds of the start of Post-processing; then the Transcript is pasted.
_Avoid_: backup, failover

**Retry**:
Sending a Post-processing request again, after a short pause, when it failed for a reason that can pass by itself (connection lost, rate limit, 5xx). Twice at most, then the Transcript is pasted.
_Avoid_: resend

**Extra parameters**:
Request parameters the user writes for the Provider, sent as written and in place of what Dimmela would send for the same key. They hold what Dimmela does not know about a model, such as how it wants to be asked to reason.
_Avoid_: custom body, overrides, advanced settings

**Mode** (`Mode`):
A named set of instructions for Post-processing. Its source is either a prompt file or a skill (`SKILL.md`): for Dimmela the two are the same thing.
_Avoid_: prompt, skill, template, preset (when talking about the concept)

**Built-in Mode** (`BuiltInModes`):
One of the Modes Dimmela ships (Clean, Markdown, Email, Prompt, Shorter, Bullets): prompt files copied to `~/.dimmela/modes` at the first launch, where the user can edit them. Dimmela updates a copy only while the user has not changed it (ADR 0006).
_Avoid_: default Mode (that is the Mode every Dictation starts with), preset

**Mode source** (`ModeSource`):
A folder the user points Dimmela at, where it looks for skills and prompt files that can become Modes. Only the ones the user enables become Modes.
_Avoid_: library, skills folder

**Default Mode** (`defaultMode`):
The Mode every Dictation starts with: the last one chosen, in Settings or during a Dictation. It can be none: the Dictation then gives the Transcript alone.
_Avoid_: active mode, selected prompt

**Mode digit**:
The position 1–9 of an enabled Mode, which the user presses during a Dictation to apply that Mode; 0 means no Post-processing.
_Avoid_: slot, hotkey number

**Mode list** (`isModeListVisible`):
The numbered list of the Mode digits shown during a Dictation: `shift` opens and closes it, the arrows move through it, a digit or `Return` closes it.
_Avoid_: picker, selector, menu

**Filler**:
A purely vocal sound with no meaning ("ehm", "uhm", "mmh") that Dimmela removes from the Transcript. Words with meaning ("cioè", "tipo") are never Fillers.
_Avoid_: filler word (for words with meaning)

### History

**History** (`History`):
The last Dictations kept by Dimmela, each with its audio, Transcript, final text and Mode, so they can be copied or Post-processed again with another Mode.
_Avoid_: log, archive

**Post-processing log** (`PostProcessingRecord`):
A text-only record of each Post-processing, kept only if the user turns it on: Transcript, Mode, prompt version, model and the LLM's answer, so the user can improve their Modes' prompts with a model of their choice. Unlike the History it has no audio and keeps far more, up to about 1 MB.
_Avoid_: history, journal, dataset

**Vocabulary** (`Vocabulary`):
The user's custom words (e.g. "Claude", "Jira") that Dimmela enforces in the Transcript.
_Avoid_: custom words, dictionary
