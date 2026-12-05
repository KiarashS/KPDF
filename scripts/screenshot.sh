#!/bin/bash
# Takes the README screenshots on a Mac with a logged-in session (CI runs this
# on GitHub's macOS runner): docs/sample.pdf open in Comment mode, then Home.
# Usage: scripts/screenshot.sh build/KPDF.app output-folder
set -euo pipefail
APP="$(cd "$(dirname "${1:-build/KPDF.app}")" && pwd)/$(basename "${1:-build/KPDF.app}")"
OUT="${2:-build/screenshots}"
mkdir -p "$OUT"
DOMAIN=com.kpdf.app

defaults write "$DOMAIN" general.restoreSession -bool false
defaults write "$DOMAIN" general.checkForUpdates -bool false
defaults write "$DOMAIN" general.appearance -string light
defaults write "$DOMAIN" view.defaultMode -string comment
defaults write "$DOMAIN" view.defaultPane -string thumbnails
defaults write "$DOMAIN" view.defaultZoom -string fitWidth

FINDER="$(mktemp -d)/window-id"
swiftc -O scripts/screenshot.swift -o "$FINDER"

capture() {
  local name="$1" id=""
  for _ in $(seq 1 30); do
    id="$("$FINDER" KPDF 2>/dev/null || true)"
    [ -n "$id" ] && break
    sleep 1
  done
  [ -n "$id" ] || { echo "KPDF window not found"; return 1; }
  sleep 3
  screencapture -x -o -l "$id" "$OUT/$name.png"
  echo "captured $OUT/$name.png"
}

# Makes the window narrow to check how the bars fit (needs UI scripting access).
narrow() {
  osascript -e 'tell application "System Events" to tell process "KPDF" to set size of window 1 to {900, 720}' 2>&1 || true
  sleep 2
}

quit_app() {
  osascript -e 'quit app "KPDF"' 2>/dev/null || pkill -x KPDF || true
  for _ in $(seq 1 20); do pgrep -x KPDF >/dev/null || return 0; sleep 0.5; done
  pkill -9 -x KPDF || true
}

# The document first, then Home, which then lists it under Recent.
open -a "$APP" "$PWD/docs/sample.pdf"
sleep 4
capture editor
# An idle app uses almost no CPU; a busy main thread means an update loop.
# CI fails the build when this is high, and the sample shows where it spins.
sleep 2
ps -o %cpu= -p "$(pgrep -x KPDF | head -1)" | tr -d ' ' > "$OUT/cpu.txt"
sample KPDF 2 -file "$OUT/editor-sample.txt" >/dev/null 2>&1 || true
quit_app
open -n "$APP"
capture home
quit_app

# The floating bars over the page, in both appearances, for checking contrast.
defaults write "$DOMAIN" view.defaultMode -string read
open -a "$APP" "$PWD/docs/sample.pdf"
capture bars-light
narrow
capture bars-narrow-light
quit_app
defaults write "$DOMAIN" general.appearance -string dark
open -a "$APP" "$PWD/docs/sample.pdf"
capture bars-dark
quit_app
defaults write "$DOMAIN" view.defaultMode -string comment
open -a "$APP" "$PWD/docs/sample.pdf"
capture editor-dark
narrow
capture editor-narrow-dark
quit_app
defaults write "$DOMAIN" general.appearance -string light
