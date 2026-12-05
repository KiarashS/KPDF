#!/bin/bash
# Takes the README screenshots on a Mac with a logged-in session (CI runs this
# on GitHub's macOS runner): Home, and docs/sample.pdf open in Comment mode.
# Usage: scripts/screenshot.sh build/KPDF.app output-folder
set -euo pipefail
APP="${1:-build/KPDF.app}"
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

open -n "$APP"
capture home
open -a "$APP" docs/sample.pdf
sleep 4
capture editor
osascript -e 'quit app "KPDF"' || pkill -x KPDF || true
