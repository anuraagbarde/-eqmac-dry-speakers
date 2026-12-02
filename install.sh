#!/bin/zsh
# Recreates the DrySpeakers helper from scratch: app bundle + login item.
# Safe to re-run; it replaces the existing install. Needs Xcode command line tools (swiftc).
set -e
HERE="${0:A:h}"
APP="$HOME/Applications/DrySpeakers.app"
AGENT="$HOME/Library/LaunchAgents/local.dryspeakers.plist"

# 1. Stop any running copy (two copies would double the audio on the speakers).
launchctl bootout "gui/$(id -u)/local.dryspeakers" 2>/dev/null || true
pkill -x DrySpeakers 2>/dev/null || true

# 2. Build the app bundle.
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$HERE/DrySpeakers-Info.plist" "$APP/Contents/Info.plist"
cp "$HERE/DrySpeakers-main.swift" "$APP/Contents/Resources/main.swift"
swiftc -O "$APP/Contents/Resources/main.swift" -o "$APP/Contents/MacOS/DrySpeakers"
codesign --force -s - "$APP"

# 3. Login item: start at login, restart if it quits.
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.dryspeakers</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/DrySpeakers</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Interactive</string>
<key>StandardErrorPath</key><string>$HOME/Library/Logs/DrySpeakers.log</string>
</dict></plist>
PLIST
launchctl bootstrap "gui/$(id -u)" "$AGENT"

sleep 3
echo "Installed. Last log lines:"
tail -3 "$HOME/Library/Logs/DrySpeakers.log" 2>/dev/null || true
echo "If macOS asks for microphone access for DrySpeakers, allow it."
