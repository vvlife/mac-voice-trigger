#!/bin/bash
# Remove mac-voice-trigger: stops both daemons and deletes its files.
set -u
APP_NAME="WorkBuddyVoiceMiddle"
BASE="${WB_BASE:-$HOME/Library/Application Support/WorkBuddyVoice}"
LOG_DIR="${WB_LOG_DIR:-$HOME/Library/Logs/WorkBuddyVoice}"

pkill -f "$APP_NAME" 2>/dev/null
pkill -f "voice_speaker.py" 2>/dev/null
sleep 1

rm -rf "$BASE"
rm -rf "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"
mkdir -p "$LOG_DIR" && rm -f "$LOG_DIR"/middle.log "$LOG_DIR"/speaker.log "$LOG_DIR"/speaker.lock

echo "Removed. Also delete the app from:"
echo "  - System Settings > Privacy & Security > Accessibility"
echo "  - System Settings > General > Login Items & Extensions"
