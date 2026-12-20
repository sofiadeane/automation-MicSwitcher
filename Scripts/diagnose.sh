#!/bin/bash
# Read-only snapshot for troubleshooting. Changes nothing; safe to run any time.
set -uo pipefail

APP="$HOME/Applications/MicSwitch.app"
BIN="$APP/Contents/MacOS/MicSwitch"

echo "== System"
echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"

echo; echo "== Installed app"
if [[ -x "$BIN" ]]; then
    "$BIN" version
    codesign --verify --strict "$APP" 2>&1 && echo "Signature: valid ($(codesign -dv "$APP" 2>&1 | grep '^Signature=' || echo 'ad-hoc'))"
    echo "LSUIElement (no Dock icon): $(defaults read "$APP/Contents/Info" LSUIElement 2>/dev/null)"
else
    echo "Not installed at $APP"
    exit 1
fi

echo; echo "== Status"
"$BIN" status

echo; echo "== Devices"
"$BIN" devices

echo; echo "== Health check"
"$BIN" diagnose
STATUS=$?

echo; echo "== Recent log entries"
tail -n 20 "$HOME/Library/Logs/MicSwitch/micswitch.log" 2>/dev/null || echo "(empty: only errors are logged by default)"
exit $STATUS
