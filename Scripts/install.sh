#!/bin/bash
# Installs MicSwitch for the current user. No sudo, nothing outside your home folder.
# Safe to run again: it replaces the app, keeps your config, and re-checks everything.
#
#   Scripts/install.sh            install the app from ./build (builds it first if missing)
#   Scripts/install.sh --rebuild  run build.sh first, even if a build exists
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_APP="$PROJECT_DIR/build/MicSwitch.app"
DEST_DIR="$HOME/Applications"
APP="$DEST_DIR/MicSwitch.app"
BIN="$APP/Contents/MacOS/MicSwitch"
BUNDLE_ID="local.micswitch.MicSwitch"
LINK_DIR="$HOME/.local/bin"
LINK="$LINK_DIR/micswitchctl"

step() { printf '\n==> %s\n' "$*"; }
warn() { printf '    ! %s\n' "$*"; }
fail() { printf '\nINSTALL FAILED: %s\n' "$*" >&2; exit 1; }

[[ $EUID -ne 0 ]] || fail "Don't run this with sudo. MicSwitch installs per user."

if [[ "${1:-}" == "--rebuild" || ! -d "$SOURCE_APP" ]]; then
    step "Building first"
    "$PROJECT_DIR/Scripts/build.sh"
fi
codesign --verify --strict "$SOURCE_APP" || fail "The built app's signature doesn't verify. Re-run Scripts/build.sh."

step "Stopping any running copy"
if [[ -x "$BIN" ]]; then
    MICSWITCH_APP="$APP" "$PROJECT_DIR/Scripts/micswitchctl" stop
else
    echo "Nothing installed yet."
fi

step "Installing to $APP"
mkdir -p "$DEST_DIR"
if [[ -e "$APP" ]]; then
    EXISTING_ID="$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null || true)"
    [[ "$EXISTING_ID" == "$BUNDLE_ID" ]] || fail "$APP exists but isn't MicSwitch ($EXISTING_ID). Not touching it."
    rm -rf "$APP"
fi
ditto "$SOURCE_APP" "$APP"
codesign --verify --strict "$APP" && echo "Signature verified."

step "Preparing configuration"
"$BIN" config validate || warn "Your existing config.json has problems (shown above). Automation stays paused until it's fixed."
echo "Config: $("$BIN" config path)"

step "Linking micswitchctl into $LINK_DIR"
mkdir -p "$LINK_DIR"
if [[ -L "$LINK" || ! -e "$LINK" ]]; then
    ln -sfn "$APP/Contents/Resources/micswitchctl" "$LINK"
    echo "Linked $LINK"
else
    warn "$LINK already exists and isn't a symlink. Left it alone; use $APP/Contents/Resources/micswitchctl directly."
fi
case ":$PATH:" in
    *":$LINK_DIR:"*) ;;
    *) warn "$LINK_DIR isn't on your PATH. Add this to ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

step "Registering start at login (SMAppService)"
LOGIN_STATUS=0
"$PROJECT_DIR/Scripts/micswitchctl" login register || LOGIN_STATUS=$?
if [[ $LOGIN_STATUS -ne 0 ]]; then
    warn "Start at login isn't enabled yet. Open System Settings → General → Login Items & Extensions"
    warn "and switch MicSwitch on, or run: micswitchctl login open-settings"
fi

step "Starting the background agent"
"$PROJECT_DIR/Scripts/micswitchctl" start
echo "On first launch it asks once for permission to show alerts (no sounds, no badges)."
echo "If a 'MicSwitch would like to send notifications' prompt appears, choose Allow or Don't Allow."
echo "Either way, the microphone switching works."
sleep 3

step "Read-only diagnostic"
"$BIN" diagnose || warn "Some checks need attention (see above)."

step "Installed"
cat <<EOF
App:     $APP
Control: micswitchctl status | devices | diagnose | edit-config
Remove:  $PROJECT_DIR/Scripts/uninstall.sh
EOF
