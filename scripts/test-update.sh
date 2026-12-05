#!/bin/bash
# Runs a whole in-app update on the CI runner: copies the freshly built app
# into a temporary folder as version 1.0.1, launches it with
# -KPDFInstallUpdateNow, and waits until the folder holds the latest release
# and that copy is running again. Then checks that nothing is left behind:
# the downloaded disk image and staged app, a mounted image, or the old app.
# Usage: scripts/test-update.sh build/KPDF.app
set -euo pipefail

APP="$1"
WORK="$(mktemp -d)"
TARGET="$WORK/Apps/KPDF.app"
mkdir -p "$WORK/Apps"
ditto "$APP" "$TARGET"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.1" "$TARGET/Contents/Info.plist"
codesign --force --deep -s - "$TARGET"

EXPECTED="$(curl -fsSL -H "Authorization: Bearer ${GH_TOKEN:-}" https://api.github.com/repos/KiarashS/KPDF/releases/latest \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"].lstrip("vV"))')"
echo "Updating a 1.0.1 copy in $TARGET to $EXPECTED"

pkill -x KPDF 2>/dev/null || true
KPDF_GITHUB_TOKEN="${GH_TOKEN:-}" "$TARGET/Contents/MacOS/KPDF" -KPDFInstallUpdateNow YES > "$WORK/update.log" 2>&1 &

UPDATES="$HOME/Library/Caches/KPDF/Updates"
cleanup_check() {
  local failed=0
  if [ -e "$UPDATES" ]; then
    echo "::error::The update's download folder is still there: $UPDATES"
    ls -la "$UPDATES"
    failed=1
  fi
  if hdiutil info | grep -q "$UPDATES"; then
    echo "::error::The update's disk image is still mounted."
    hdiutil info
    failed=1
  fi
  if [ -e "$TARGET.previous" ]; then
    echo "::error::The old app was left next to the new one: $TARGET.previous"
    failed=1
  fi
  [ "$failed" = 0 ] || exit 1
  echo "Cleaned up: no download folder, no mounted disk image, no old app."
}

version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TARGET/Contents/Info.plist" 2>/dev/null || echo missing; }
for _ in $(seq 1 180); do
  if [ "$(version)" = "$EXPECTED" ] && pgrep -f "$TARGET/Contents/MacOS/KPDF" >/dev/null; then
    echo "Updated to $(version) and relaunched."
    cat "$WORK/update.log"
    pkill -f "$TARGET/Contents/MacOS/KPDF" || true
    cleanup_check
    exit 0
  fi
  sleep 1
done
echo "::error::The in-app update didn't finish. Version on disk: $(version)"
cat "$WORK/update.log"
ls -la "$WORK/Apps" "$HOME/Library/Caches/KPDF/Updates" 2>/dev/null || true
pkill -f "$TARGET/Contents/MacOS/KPDF" || true
exit 1
