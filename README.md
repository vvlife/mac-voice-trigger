# mac-voice-trigger

![mac-voice-trigger](assets/cover.png)

**Push-to-talk for WorkBuddy chat — hold the mouse middle button, speak, release. The text lands in the chat box and is sent for you. Replies can be read aloud with free neural TTS.**

macOS 13+ (Apple Silicon and Intel) · no subscription · no API key

[中文说明](#中文说明) · [Install](#install) · [Limits](#hard-limits) · [License](#license)

---

## What it actually does

```
hold middle button  ->  WorkBuddy comes forward, dictation starts
speak
release             ->  dictation stops, wait until the text is stable, press Return
```

And on the way back:

```
WorkBuddy finishes an answer  ->  spoken aloud (edge-tts neural voice)
click the middle button       ->  playback stops instantly
```

Hold the button again and you are talking over the silence, with no window switching and
no mouse hunting for the microphone icon.

## Why not just a keyboard shortcut

A shortcut can start and stop dictation, but it cannot know **when the recognized text has
actually arrived**. Speech recognition latency grows with sentence length, so any fixed delay
either cuts long sentences in half or presses Enter on an empty box. This daemon polls the
WorkBuddy input field through the Accessibility API and sends only after the text exists and
has stopped changing for 0.7 s. That is the difference between "usually works" and "works".

## Install

```bash
git clone https://github.com/vvlife/mac-voice-trigger.git
cd mac-voice-trigger
bash scripts/install.sh
```

The installer compiles the trigger daemon, sets up a private Python venv with `edge-tts`,
and installs `WorkBuddyVoiceMiddle.app` to `/Applications`.

Then two steps macOS does not allow scripts to perform:

1. **System Settings → Privacy & Security → Accessibility** — add
   `/Applications/WorkBuddyVoiceMiddle.app` and switch it on.
2. **System Settings → General → Login Items & Extensions** — add the same app.

Finally:

```bash
open /Applications/WorkBuddyVoiceMiddle.app
```

Hold the middle button for ~1.5 s, say something, release. Watch it work:

```bash
tail -f ~/Library/Logs/WorkBuddyVoice/middle.log
```

## Also usable as a WorkBuddy skill

The same folder is a valid WorkBuddy skill. Copy it into your skills directory and WorkBuddy
can install, debug and reconfigure this setup by itself:

```bash
cp -R mac-voice-trigger ~/.workbuddy/skills/
```

Then ask: *"set up the middle button to talk to you"*, or *"my middle button stopped working"*.

## Configure

| Setting | Default | Where |
|---|---|---|
| Voice | `zh-CN-XiaoyiNeural` | `WB_VOICE` env, or `VOICE` in `voice_speaker.py` |
| Speed / pitch | `+8%` / `+0Hz` | `WB_RATE`, `WB_PITCH` |
| Hold-to-start threshold | `0.45 s` | `startDelay` in `wb_middle_voice.swift` |
| Text-stable window before Enter | `0.7 s` | `armSend()` |
| Trigger button | middle (2) | `button == 2` in the tap callback |

Chinese voices worth trying: `zh-CN-XiaoxiaoNeural` (warm female), `zh-CN-XiaoyiNeural`
(lively female), `zh-CN-YunxiNeural` (young male), `zh-HK-HiuMaanNeural` (Cantonese).

Full voice list:

```bash
~/Library/Application\ Support/WorkBuddyVoice/venv/bin/edge-tts --list-voices | grep zh-
```

## Hard limits

- **Never rebuild an installation that works.** The Accessibility grant is pinned to the code
  signature hash; an ad-hoc rebuild gets a new hash and the old grant silently stops matching
  while the toggle still shows "on". Remove the app from Accessibility and re-add it.
- **The Siri Remote / Apple TV Remote cannot be the trigger.** Its buttons travel over macOS's
  private CoreRC channel: CGEvent taps receive nothing, `IOHIDManager` cannot open the streams,
  and even volume presses do not change system volume. A paid app called *Remote Buddy* is the
  only known workaround. A one-key macro keyboard (shows up as `F13`) or a phone running
  BTT Remote both work fine.
- **edge-tts needs a network connection.** Offline it falls back to macOS `say`.
- Read-aloud relies on WorkBuddy writing its session log under `~/.workbuddy/projects/`.

Diagnostics and every failure mode found while building this:
[`references/troubleshooting.md`](references/troubleshooting.md).
Design rationale: [`references/architecture.md`](references/architecture.md).

## Roadmap

- [ ] configurable button (side buttons, `F13`, vendor HID keys)
- [ ] wake-word alternative for hands-free use
- [ ] per-app profiles (different delays for different input widgets)
- [ ] Windows port

## License

**Free for personal and non-commercial use.** Commercial use, redistribution inside a paid
product, or company-wide deployment requires a paid license — see [COMMERCIAL.md](COMMERCIAL.md).

---

## 中文说明

**按住鼠标中键说话，松开自动发送；WorkBuddy 的回答会用免费神经语音念出来。**

只支持 macOS 13 以上（Apple Silicon / Intel 均可）。不需要订阅，不需要 API Key。

**装法**

```bash
git clone https://github.com/vvlife/mac-voice-trigger.git
cd mac-voice-trigger
bash scripts/install.sh
```

脚本会编译中键程序、装好 edge-tts 语音引擎，并把 App 放到 `/Applications`。之后有两步必须你手动点：

1. 系统设置 → 隐私与安全性 → **辅助功能**：添加 `WorkBuddyVoiceMiddle.app` 并打开开关
2. 系统设置 → 通用 → **登录项与扩展**：把同一个 App 加进去

然后 `open /Applications/WorkBuddyVoiceMiddle.app`，按住中键约 1.5 秒说话，松开即可。

**为什么不用快捷键**：快捷键不知道语音识别什么时候真正出结果，固定延迟要么把长句截断、要么对着空输入框回车。这个程序用辅助功能接口读输入框，等文字稳定 0.7 秒才按回车。

**几个坑**（详见 `references/troubleshooting.md`）

- 重新编译会让辅助功能授权失效（授权绑在签名哈希上），装好之后别再编译
- Apple TV 遥控器做不了触发器，它走 macOS 私有 CoreRC 通道，BTT 和系统事件层都拿不到
- edge-tts 需要联网，断网会自动退回系统自带的 `say`

**授权**：个人与非商业用途免费；商业用途（公司内部部署、打包进付费产品、对外收费服务）需要购买商业授权，见 [COMMERCIAL.md](COMMERCIAL.md)。
