#!/bin/bash
# mac-voice-trigger installer (macOS only)
# Middle mouse button = push-to-talk for WorkBuddy chat, plus read-aloud of replies.
set -u

APP_NAME="WorkBuddyVoiceMiddle"
BASE="${WB_BASE:-$HOME/Library/Application Support/WorkBuddyVoice}"
LOG_DIR="${WB_LOG_DIR:-$HOME/Library/Logs/WorkBuddyVoice}"
BUNDLE_ID="${WB_BUNDLE_ID:-com.tencent.workbuddy.mac}"
VOICE="${WB_VOICE:-zh-CN-XiaoyiNeural}"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"

say_step() { printf "\n\033[1m== %s ==\033[0m\n" "$1"; }
say_ok()   { printf "  ok  %s\n" "$1"; }
say_warn() { printf "  !!  %s\n" "$1"; }

if [ "$(uname -s)" != "Darwin" ]; then
  echo "This skill only works on macOS." >&2
  exit 1
fi

say_step "1/6 Prepare directories"
mkdir -p "$BASE" "$LOG_DIR"
cp "$SRC_DIR/voice_speaker.py" "$BASE/voice_speaker.py"
cp "$SRC_DIR/wb_middle_voice.swift" "$BASE/wb_middle_voice.swift"
chmod +x "$BASE/voice_speaker.py"
say_ok "$BASE"

say_step "2/6 Python environment + edge-tts (free neural TTS)"
if [ ! -x "$BASE/venv/bin/python" ]; then
  /usr/bin/python3 -m venv "$BASE/venv" || { say_warn "venv creation failed"; exit 1; }
fi
"$BASE/venv/bin/pip" install -q --upgrade pip >/dev/null 2>&1
if "$BASE/venv/bin/pip" install -q edge-tts >/dev/null 2>&1; then
  say_ok "edge-tts installed"
else
  say_warn "edge-tts install failed (offline?). Will fall back to macOS say."
fi

say_step "3/6 Compile the middle-button daemon"
ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ]; then TARGET="arm64-apple-macos13.0"; else TARGET="x86_64-apple-macos13.0"; fi
xcrun --find swiftc >/dev/null 2>&1 || { say_warn "Xcode Command Line Tools missing: run 'xcode-select --install'"; exit 1; }
if ! swiftc -O -target "$TARGET" -framework Cocoa -framework ApplicationServices \
     "$BASE/wb_middle_voice.swift" -o "$BASE/wb_middle_voice" 2>/tmp/wb_build.log; then
  say_warn "compile failed:"; cat /tmp/wb_build.log; exit 1
fi
say_ok "binary built for $ARCH (minos 13.0)"

say_step "4/6 Build the background app bundle"
APP_DIR="$BASE/apps/$APP_NAME.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BASE/wb_middle_voice" "$APP_DIR/Contents/MacOS/$APP_NAME"
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$APP_NAME</string>
<key>CFBundleIdentifier</key><string>com.vivy.wbmiddle</string>
<key>CFBundleName</key><string>$APP_NAME</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1.0</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 && say_ok "ad-hoc signed"

say_step "5/6 Install to /Applications"
TARGET_APP="/Applications/$APP_NAME.app"
if ! cp -R "$APP_DIR" /Applications/ 2>/dev/null; then
  mkdir -p "$HOME/Applications"
  TARGET_APP="$HOME/Applications/$APP_NAME.app"
  cp -R "$APP_DIR" "$TARGET_APP"
  say_warn "no write access to /Applications, installed to $HOME/Applications"
fi
say_ok "$TARGET_APP"

say_step "6/6 Done - two manual steps left (macOS requires them)"
cat <<TXT
  A. System Settings > Privacy & Security > Accessibility: add and enable
     $TARGET_APP
     (also add it under Input Monitoring if your macOS version lists it there)

  B. System Settings > General > Login Items & Extensions: add the same app
     so it starts after reboot.

  Then launch it once:
     open "$TARGET_APP"

  Logs: $LOG_DIR/middle.log and $LOG_DIR/speaker.log
  Voice: WB_VOICE=$VOICE (see references/troubleshooting.md to change it)
  Note: recompiling the binary invalidates the Accessibility grant.
        If middle click stops working after a rebuild, remove and re-add the app.
TXT
