#!/bin/bash
# Removes MicSwitch and everything it created at runtime. Safe to run more than once.
#
#   Scripts/uninstall.sh                  remove the app + config + logs, keep the source code
#   Scripts/uninstall.sh --remove-source  also move ~/Developer/MicSwitch to the Trash
#                                         (asks you to type a confirmation first)
#
# What it deliberately does NOT touch: Bluetooth pairings, audio settings, other apps'
# files, and anything macOS manages itself (Notification Center history, system diagnostic reports).
set -uo pipefail

APP="$HOME/Applications/MicSwitch.app"
BIN="$APP/Contents/MacOS/MicSwitch"
BUNDLE_ID="local.micswitch.MicSwitch"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LINK="$HOME/.local/bin/micswitchctl"
REMOVE_SOURCE=0
[[ "${1:-}" == "--remove-source" ]] && REMOVE_SOURCE=1

# Every runtime path MicSwitch can create. Nothing else gets deleted.
RUNTIME_PATHS=(
    "$HOME/Library/Application Support/MicSwitch"
    "$HOME/Library/Logs/MicSwitch"
    "$HOME/Library/Caches/$BUNDLE_ID"
    "$HOME/Library/HTTPStorages/$BUNDLE_ID"
    "$HOME/Library/HTTPStorages/$BUNDLE_ID.binarycookies"
    "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"
    "$HOME/Library/Preferences/$BUNDLE_ID.plist"
)

REPORT=()
note() { REPORT+=("$*"); printf '    %s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }

[[ $EUID -ne 0 ]] || { echo "Don't run this with sudo." >&2; exit 1; }

is_ours() {
    [[ -d "$APP" ]] && [[ "$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)" == "$BUNDLE_ID" ]]
}

step "1. Unregistering start at login"
if is_ours; then
    "$BIN" login unregister
    note "Login item: $("$BIN" login status 2>/dev/null || true)"
else
    note "Login item: app not installed, nothing to unregister."
fi

step "2. Stopping the agent"
PIDS="$(pgrep -f "$BIN" || true)"
if [[ -n "$PIDS" ]]; then
    kill -TERM $PIDS 2>/dev/null
    for _ in $(seq 1 20); do pgrep -f "$BIN" >/dev/null || break; sleep 0.25; done
fi
if pgrep -f "$BIN" >/dev/null; then
    note "Agent: STILL RUNNING (pid $(pgrep -f "$BIN" | tr '\n' ' ')). Quit it in Activity Monitor."
else
    note "Agent: not running."
fi

step "3. Removing the app"
if is_ours; then
    rm -rf "$APP" && note "Removed $APP"
elif [[ -e "$APP" ]]; then
    note "Left $APP alone: it isn't MicSwitch."
else
    note "App: already gone."
fi

step "4–7. Removing configuration, logs, caches and preferences"
# Clear the cached preferences domain first so cfprefsd doesn't write the plist back.
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
for path in "${RUNTIME_PATHS[@]}"; do
    if [[ -e "$path" ]]; then
        rm -rf "$path" && note "Removed $path"
    fi
done

step "8. Removing the micswitchctl link"
if [[ -L "$LINK" ]] && [[ "$(readlink "$LINK")" == *"MicSwitch.app/Contents/Resources/micswitchctl" ]]; then
    rm -f "$LINK" && note "Removed $LINK"
elif [[ -e "$LINK" ]]; then
    note "Left $LINK alone: it isn't the link the installer made."
else
    note "Link: already gone."
fi

step "9. Verifying"
LEFT=0
pgrep -f "$BIN" >/dev/null && { note "FAIL: agent still running."; LEFT=1; }
[[ -e "$APP" ]] && is_ours && { note "FAIL: app still installed."; LEFT=1; }
for path in "${RUNTIME_PATHS[@]}"; do
    [[ -e "$path" ]] && { note "FAIL: $path still exists."; LEFT=1; }
done
[[ $LEFT == 0 ]] && note "Verified: no MicSwitch app, process or runtime data left."

if [[ $REMOVE_SOURCE == 1 ]]; then
    step "Optional: removing the source project"
    echo "This moves $PROJECT_DIR (your source code) to the Trash."
    read -r -p "Type DELETE to confirm, anything else to keep it: " answer
    if [[ "$answer" == "DELETE" ]]; then
        TRASH_TARGET="$HOME/.Trash/MicSwitch-source-$(date +%Y%m%d-%H%M%S)"
        mv "$PROJECT_DIR" "$TRASH_TARGET" && note "Moved source to $TRASH_TARGET (empty the Trash to delete it for good)."
    else
        note "Source kept at $PROJECT_DIR"
    fi
else
    note "Source kept at $PROJECT_DIR (use --remove-source to remove it too)."
fi

step "Cleanup report"
printf '  • %s\n' "${REPORT[@]}"
cat <<'EOF'

Not touched, on purpose:
  • Bluetooth pairings and audio device settings.
  • macOS-managed records: Notification Center history and the notification
    permission entry, and System Settings' background-item records. macOS keeps
    or clears those itself.
EOF
exit $LEFT
