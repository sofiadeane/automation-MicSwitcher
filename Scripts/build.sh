#!/bin/bash
# Builds, tests and packages MicSwitch.app into ./build. Touches nothing outside the project.
#
#   Scripts/build.sh               build + test + package + sign
#   Scripts/build.sh --skip-tests  same, minus the tests (not recommended)
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP="$BUILD_DIR/MicSwitch.app"
RUN_TESTS=1
[[ "${1:-}" == "--skip-tests" ]] && RUN_TESTS=0

step() { printf '\n==> %s\n' "$*"; }
fail() { printf '\nBUILD FAILED: %s\n' "$*" >&2; exit 1; }

cd "$PROJECT_DIR"

step "Checking the toolchain"
command -v swift >/dev/null || fail "swift not found. Install Xcode or the Command Line Tools."
command -v codesign >/dev/null || fail "codesign not found."
xcode-select -p >/dev/null 2>&1 || fail "No developer directory selected (xcode-select -p)."
echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"
swift --version 2>&1 | head -1
echo "Developer dir: $(xcode-select -p)"

step "Compiling (release, Swift 6 language mode)"
mkdir -p "$BUILD_DIR"
swift build -c release > "$BUILD_DIR/build.log" 2>&1 || { tail -30 "$BUILD_DIR/build.log"; fail "compile error"; }
if grep -q "warning:" "$BUILD_DIR/build.log"; then grep "warning:" "$BUILD_DIR/build.log"; fi
echo "Compiled OK."
BINARY="$(swift build -c release --show-bin-path)/MicSwitch"
[[ -x "$BINARY" ]] || fail "expected binary at $BINARY"

if [[ $RUN_TESTS == 1 ]]; then
    step "Running tests (mocks + read-only CoreAudio checks; no audio settings change)"
    TEST_STATUS=0
    swift test > "$BUILD_DIR/test.log" 2>&1 || TEST_STATUS=$?
    grep -E "error:|skipped|Executed [0-9]+ tests" "$BUILD_DIR/test.log" | tail -12 || true
    [[ $TEST_STATUS == 0 ]] || fail "tests failed (full output in build/test.log)"
fi

step "Packaging $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/MicSwitch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Config/default-config.json "$APP/Contents/Resources/default-config.json"
cp Scripts/micswitchctl "$APP/Contents/Resources/micswitchctl"
chmod 755 "$APP/Contents/Resources/micswitchctl"
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null || fail "Info.plist is malformed"

step "Signing (ad-hoc, hardened runtime, no entitlements)"
# There's no Developer ID on this machine, and none is needed to run a locally
# built app. Ad-hoc signing gives the bundle a sealed, verifiable identity.
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP" 2>&1
codesign --display --verbose=2 "$APP" 2>&1 | grep -E "Identifier|Format|Signature|flags|TeamIdentifier" || true
ENTITLEMENTS="$(codesign --display --entitlements - "$APP" 2>/dev/null | grep -c "<key>" || true)"
echo "Entitlements: ${ENTITLEMENTS:-0}"

step "Done"
echo "Built $APP"
echo "Next: Scripts/install.sh"
