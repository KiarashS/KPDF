#!/bin/bash
# Runs a whole in-app update on the CI runner: copies the freshly built app
# into a temporary folder as version 1.0.1, launches it with
# -KPDFInstallUpdateNow, and waits until the folder holds the latest release
# and that copy is running again.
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

version() { /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TARGET/Contents/Info.plist" 2>/dev/null || echo missing; }
for _ in $(seq 1 180); do
  if [ "$(version)" = "$EXPECTED" ] && pgrep -f "$TARGET/Contents/MacOS/KPDF" >/dev/null; then
    echo "Updated to $(version) and relaunched."
    cat "$WORK/update.log"
    pkill -f "$TARGET/Contents/MacOS/KPDF" || true
    exit 0
  fi
  sleep 1
done
echo "::error::The in-app update didn't finish. Version on disk: $(version)"
cat "$WORK/update.log"
ls -la "$WORK/Apps" "$HOME/Library/Caches/KPDF/Updates" 2>/dev/null || true
pkill -f "$TARGET/Contents/MacOS/KPDF" || true
exit 1
