#!/bin/bash
# Launches a copy of the new build numbered 1.0.1 the way a user would, with
# an automatic update check due, and checks that the Software Update window
# opens and KPDF keeps running. KPDF 1.0.36 crashed at this point.
# Usage: scripts/test-update-window.sh build/KPDF.app output-folder
set -euo pipefail

APP="$1"
OUT="${2:-build/screenshots}"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
TARGET="$WORK/Apps/KPDF.app"
mkdir -p "$WORK/Apps"
ditto "$APP" "$TARGET"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.1" "$TARGET/Contents/Info.plist"
codesign --force --deep -s - "$TARGET"

FINDER="$WORK/window-id"
swiftc -O scripts/screenshot.swift -o "$FINDER"

DOMAIN=com.kpdf.app
defaults write "$DOMAIN" general.checkForUpdates -bool true
defaults write "$DOMAIN" general.restoreSession -bool false
defaults delete "$DOMAIN" general.lastUpdateCheck 2>/dev/null || true
defaults delete "$DOMAIN" general.skippedUpdate 2>/dev/null || true

pkill -x KPDF 2>/dev/null || true
KPDF_GITHUB_TOKEN="${GH_TOKEN:-}" "$TARGET/Contents/MacOS/KPDF" > "$WORK/app.log" 2>&1 &
PID=$!

finish() {
  kill "$PID" 2>/dev/null || true
  defaults write "$DOMAIN" general.checkForUpdates -bool false
}
trap finish EXIT

ID=""
for _ in $(seq 1 40); do
  kill -0 "$PID" 2>/dev/null || { echo "::error::KPDF quit before the Software Update window appeared."; cat "$WORK/app.log"; exit 1; }
  ID="$("$FINDER" KPDF "Software Update" 2>/dev/null || true)"
  [ -n "$ID" ] && break
  sleep 1
done
[ -n "$ID" ] || { echo "::error::The Software Update window didn't open."; cat "$WORK/app.log"; exit 1; }

# The crash in 1.0.36 came a moment after the window opened.
sleep 6
kill -0 "$PID" 2>/dev/null || { echo "::error::KPDF crashed after opening the Software Update window."; cat "$WORK/app.log"; exit 1; }
screencapture -x -o -l "$ID" "$OUT/software-update.png"
echo "The Software Update window opened and KPDF kept running."
