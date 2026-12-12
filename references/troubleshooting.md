# Troubleshooting (macOS)

## Middle click does nothing

1. Check the daemon is running: `pgrep -fl WorkBuddyVoiceMiddle`
2. Read `~/Library/Logs/WorkBuddyVoice/middle.log`. The first line reports trust:
   - `trusted=true` -> permission fine, look further down for `middle DOWN`
   - `trusted=false` -> Accessibility grant is missing or stale
3. Recurring `TAP_FAILED - Accessibility permission missing` means the tap cannot be created.
   Remove the app from Accessibility, quit it, add it again, then relaunch.
4. **Root cause seen in practice:** the binary was recompiled after the grant was given.
   macOS pins the grant to the code signature hash; an ad-hoc signed rebuild gets a new hash,
   so the old entry silently stops matching even though the toggle still shows "on".
   Fix: delete the entry, re-add the freshly built app. Never recompile a working install.

## Speech does not stop on middle click

- The trigger app writes `stop.signal`; the speaker watches it.
  Older builds only wrote `middle.log`, so `voice_speaker.py` also greps the log for `middle DOWN`.
- `killall say` cannot stop `afplay` (the edge-tts player). Do not rely on it.
- Verify the reference implementation logic with a fake signal:
  echo "middle DOWN" >> ~/Library/Logs/WorkBuddyVoice/middle.log  (legacy path)
  or: touch "$HOME/Library/Application Support/WorkBuddyVoice/stop.signal"
  The speaker log should print `speech interrupted`.

## Nothing is spoken at all

1. `pgrep -fl voice_speaker.py` - is it alive?
2. `tail ~/Library/Logs/WorkBuddyVoice/speaker.log` - look for `voice speaker ready` and `SPEAK`.
3. The speaker only reads `~/.workbuddy/projects/*/*.jsonl`, the newest file by mtime.
   If no assistant text was appended, nothing is spoken.
4. `engine=say` in the log means edge-tts is missing: reinstall the venv, or accept the fallback.

## Voice sounds robotic / wrong language

`WB_VOICE` chooses the edge-tts voice. Useful Chinese ones:

| Voice | Character |
|---|---|
| `zh-CN-XiaoxiaoNeural` | warm female, closest to mainstream assistant voices |
| `zh-CN-XiaoyiNeural` | lively female |
| `zh-CN-YunxiNeural` | young male |
| `zh-CN-YunjianNeural` | deep male |
| `zh-HK-HiuMaanNeural` | Cantonese female |

List all: `~/Library/Application Support/WorkBuddyVoice/venv/bin/edge-tts --list-voices | grep zh-`
Then edit `VOICE = ...` in `voice_speaker.py` and restart the app.

## Replies are too long to listen to

Add a voice-mode rule to `~/.workbuddy/MEMORY.md`:

- one-sentence conclusion first, then at most two supporting sentences
- no tables, code blocks, bullet lists, links or emoji in spoken answers
- offer to expand instead of expanding

## Auto-send fires too early or never

The daemon does not use a fixed delay. It polls the WorkBuddy input box through the
Accessibility API and presses Return once the text exists and has been stable for 0.7s.
If you see `no AX element`, WorkBuddy is not running or the window is not reachable;
if you see `timeout`, raise the 12s cap in `armSend()`.

## Siri Remote / Apple TV Remote as the trigger

Does not work and cannot be made to work with this approach:

- macOS exposes it as USB HID `vid 05AC / pid 0315`, but its buttons travel over the private
  CoreRC channel. `CGEvent` taps see nothing, `IOHIDManager` cannot open the streams
  (`RegisterService=No`, held by `dex`), and volume presses do not change system volume.
- Only Apple TV app / Keynote-style apps receive those events.
- Third-party paid app *Remote Buddy* is the known workaround.

Practical alternatives: a one-key macro keyboard (appears as F13), a phone running
BTT Remote, or the mouse middle button used here.

## Keyboard trigger as an alternative

BetterTouchTool can bind hold/release on a normal key:

- trigger: key down / key up pair (or "tap and hold")
- key down action: `tell application "WorkBuddy" to activate` then `keystroke "d" using command down`
- key up action: same, then `key code 36` after the text appears

Prefer the Swift daemon when you need the text-stability check before pressing Return.
