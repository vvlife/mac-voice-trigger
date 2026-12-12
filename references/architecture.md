# Architecture

```
 middle mouse button
        |
        v
 CGEvent tap (wb_middle_voice, needs Accessibility)
        |
        |-- mouse down --+--> touch stop.signal  ---> speaker aborts playback
        |                |
        |                +--> held >= 0.45s --> activate WorkBuddy --> Cmd+D (start dictation)
        |
        |-- mouse up ----+--> click only: done
                         |
                         +--> held >= 0.45s --> Cmd+D (stop dictation)
                                              --> poll AX input box until text is stable 0.7s
                                              --> Return (send)

 WorkBuddy app writes ~/.workbuddy/projects/*/*.jsonl
        |
        v
 voice_speaker.py (read-only tail, quiet 1.6s)
        |
        |-- edge-tts --> mp3 chunks --> afplay
        +-- edge-tts unavailable --> say -v Tingting
```

## Why each decision

**CGEvent tap instead of BetterTouchTool.** BTT can bind a key, but it cannot read the
WorkBuddy input box, so it must guess a fixed delay between "dictation stopped" and
"press Return". Speech recognition latency scales with sentence length, so a fixed delay
either truncates long sentences or sends before the text arrives. The tap daemon keeps
full control over timing.

**Cmd+D instead of clicking the mic button.** The microphone button is a UI element inside
an Electron window; its position moves with window geometry and focus, and clicking it
races the window animation. `Cmd+D` is WorkBuddy's documented toggle for dictation.

**AX polling instead of a fixed sleep.** Reading `kAXValueAttribute` of the focused text
field gives the real state: send only after non-empty and stable for 0.7s.

**Stop signal file instead of `killall say`.** The neural engine plays mp3 through
`afplay`, and `killall say` matches process names, not audio streams. Renaming or
symlinking `afplay` does not work either, because the process name comes from the real
path. A signal file plus a `gen` counter invalidates the whole queued chunk list, so the
remaining sentences are dropped instead of played one after another.

**Chunked streaming synthesis.** A single long synthesis call blocks for seconds before
any audio starts. Splitting at sentence boundaries (~130 chars) and synthesising ahead
in a producer thread starts playback in ~1.5s and stays smooth for long replies.

**Login item instead of launchd.** On some managed macOS setups `launchctl bootstrap`
fails with `EIO` for the GUI domain. Registering the bundled `.app` as a login item
works in that environment.

## Files

| Path | Role |
|---|---|
| `~/Library/Application Support/WorkBuddyVoice/wb_middle_voice.swift` | source of the trigger daemon |
| `.../voice_speaker.py` | read-aloud daemon |
| `.../venv/` | edge-tts runtime |
| `.../stop.signal` | written by the trigger, watched by the speaker |
| `~/Library/Logs/WorkBuddyVoice/middle.log` | trigger diagnostics |
| `~/Library/Logs/WorkBuddyVoice/speaker.log` | speaker diagnostics |
| `/Applications/WorkBuddyVoiceMiddle.app` | login item wrapper (`LSUIElement`, no dock icon) |
