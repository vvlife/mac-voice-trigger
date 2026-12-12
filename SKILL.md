---
name: mac-voice-trigger
description: macOS-only setup that turns a mouse middle button (or any HID key) into push-to-talk for WorkBuddy chat, sends the recognized text automatically, and reads WorkBuddy replies aloud with free neural TTS. This skill should be used when the user wants to talk to WorkBuddy with a hardware button, wants replies spoken out loud, or needs to debug an existing setup (Accessibility grants, edge-tts voice, BetterTouchTool presets, unsupported Siri Remote).
agent_created: true
---

# Mac Voice Trigger

Push-to-talk for WorkBuddy chat on macOS, driven by a physical button instead of clicking the
microphone icon. Hold the button, speak, release: the text appears in the chat input and is sent
automatically. Optional read-aloud of every reply.

## When to use

- "I want to press a button and talk to WorkBuddy"
- "Make WorkBuddy read its answers out loud"
- "My middle button / macro key stopped working after an update" (permission debugging)
- "Can I use an Apple TV remote as the trigger?" -> see the Siri Remote section; the answer is no
- Do not use this on Windows or Linux. Do not use it to replace WorkBuddy's built-in
  in-app dictation (hold Option inside the window) when the user never leaves the app.

## How it works

Two processes, both started at login:

| Process | Role |
|---|---|
| `WorkBuddyVoiceMiddle.app` | CGEvent tap on the middle button. Holds >= 0.45s: activate WorkBuddy, `Cmd+D` to start dictation; on release `Cmd+D` again, wait until the input box text is stable, press Return. A plain click only stops playback. |
| `voice_speaker.py` | Read-only tail of `~/.workbuddy/projects/*/*.jsonl`. After an assistant turn is quiet for 1.6s, synthesises speech with edge-tts and plays it via `afplay`. |

Details and rationale: `references/architecture.md`.

## Install

Run the installer from this skill directory:

```bash
bash scripts/install.sh
```

It creates `~/Library/Application Support/WorkBuddyVoice/` (source, Python venv with edge-tts,
compiled binary, `.app` bundle) and installs the app to `/Applications`.

Two steps require the human, because macOS forbids doing them programmatically:

1. **Privacy & Security > Accessibility**: add `/Applications/WorkBuddyVoiceMiddle.app` and enable it.
   Add it under **Input Monitoring** as well if that pane lists it.
2. **General > Login Items & Extensions**: add the same app.

Then `open /Applications/WorkBuddyVoiceMiddle.app`.

## Verify

```bash
pgrep -fl WorkBuddyVoiceMiddle            # trigger alive?
tail -5 ~/Library/Logs/WorkBuddyVoice/middle.log
```

Expected first line: `trusted=true`. Then hold the middle button for about 1.5s, speak, release and
check that the log shows `middle DOWN` -> `Cmd+D start` -> `middle UP` -> `Cmd+D stop` ->
`AX text len=...` -> `Return sent (stable text)`.

For read-aloud: `tail ~/Library/Logs/WorkBuddyVoice/speaker.log`, expect
`voice speaker ready (engine=edge, ...)` and then `SPEAK (...)`.

## Customise

| What | How |
|---|---|
| Voice | `WB_VOICE` (default `zh-CN-XiaoyiNeural`); list with `.../venv/bin/edge-tts --list-voices` |
| Speed / pitch | `WB_RATE` (default `+8%`), `WB_PITCH` |
| Hold threshold | `startDelay` in `wb_middle_voice.swift` (default 0.45s) |
| WorkBuddy bundle id | `WB_BUNDLE_ID` at build time |
| Button | change the `button == 2` guard in the tap callback (0 left, 1 right, 2 middle) |

After editing `wb_middle_voice.swift` the binary must be rebuilt, which **invalidates the
Accessibility grant**: remove the app from Accessibility, rebuild, add it back.
Prefer tuning the Python side, which needs no re-grant.

## Hard limits

- **Never recompile an installation that works.** The grant is pinned to the code signature hash.
- **Siri Remote / Apple TV Remote cannot trigger this.** Its buttons travel over macOS's private
  CoreRC channel; CGEvent taps receive nothing, `IOHIDManager` cannot open it, and even volume
  presses do not reach the system. Remote Buddy (paid) is the only known workaround.
- **edge-tts needs a network connection.** Offline, the speaker falls back to `say`.
- Read-aloud requires the session log to be written under `~/.workbuddy/projects/`.

More failure modes: `references/troubleshooting.md`.
