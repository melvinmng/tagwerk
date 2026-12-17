#!/bin/zsh
# Builds the Tagwerk app from the current working tree and installs it on the iPhone.
# Signing settings and the device identifier are read from the local config file.
#
# Usage: scripts/install-dev.sh
# Exit codes: 0 installed, 1 build failed, 2 install failed, 64 configuration missing, 75 provisioning deferred
# On success it sets last-installed.<bundle> to "dev", which disables the refresh fallback until the next refresh install.
# The hourly refresh job keeps the dev build on the device until origin/main differs from the last refresh install
# (new commit on main), the profile is due, or refresh-install.sh --force is used.
# The watch app joins the build only with WATCH_ENABLED=1 in the local config (README, "Apple Watch": the signing of its two
# App IDs has to be confirmed once in Xcode first); without it the script builds and installs the phone alone. With
# WATCH_ENABLED=1 the iOS app carries the watch app (Tagwerk.app/Watch), and the optional WATCH_DEVICE_ID installs it on the
# watch directly; without it, the Watch app on the iPhone installs it ("Verfügbare Apps" or automatic installation).
# A failing direct watch install never fails the script.

set -euo pipefail

export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

REPO_ROOT="${0:A:h:h}"
DERIVED="$HOME/Library/Developer/Tagwerk/DerivedData-dev"
LOG_DIR="$HOME/Library/Logs/Tagwerk"
STATE_DIR="$HOME/Library/Application Support/Tagwerk"
BUILD_LOG="$LOG_DIR/install-dev-build.log"
INSTALL_LOG="$LOG_DIR/install-dev-install.log"

source "$REPO_ROOT/scripts/install-config.zsh" || exit 64

mkdir -p "$LOG_DIR" "$STATE_DIR"

# Removes the device identifier from any text passed through the pipe.
redact_device_id() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    print -r -- "${line//$DEVICE_ID/<device>}"
  done
}

echo "==> Generating Xcode project"
(cd "$REPO_ROOT/app" && xcodegen --quiet)

echo "==> Building for device (log: $BUILD_LOG)"
if ! can_update_provisioning; then
  echo "Console locked or unavailable. Unlock the Mac and retry the installation." >&2
  exit 75
fi
if ! xcodebuild -project "$REPO_ROOT/app/Tagwerk.xcodeproj" -scheme Tagwerk \
    -destination "id=$DEVICE_ID" -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    "${BUILD_SETTINGS[@]}" build 2>&1 | redact_device_id > "$BUILD_LOG"; then
  echo "Build failed. Last lines of the log:" >&2
  tail -n 20 "$BUILD_LOG" >&2
  exit 1
fi
grep -E "BUILD (SUCCEEDED|FAILED)" "$BUILD_LOG" || true

APP_PATH="$DERIVED/Build/Products/Debug-iphoneos/Tagwerk.app"

echo "==> Installing on device (log: $INSTALL_LOG)"
if ! xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH" 2>&1 | redact_device_id > "$INSTALL_LOG"; then
  echo "Install failed. Last lines of the log:" >&2
  tail -n 10 "$INSTALL_LOG" >&2
  exit 2
fi
# Optional: the watch app straight to the watch. Best effort; the iPhone's Watch app installs it otherwise.
if [[ "$WATCH_ENABLED" == "1" && -n "$WATCH_DEVICE_ID" ]]; then
  WATCH_APP_PATH="$DERIVED/Build/Products/Debug-watchos/TagwerkWatch.app"
  echo "==> Installing on watch (log: $INSTALL_LOG)"
  if [[ -d "$WATCH_APP_PATH" ]] && xcrun devicectl device install app --device "$WATCH_DEVICE_ID" "$WATCH_APP_PATH" 2>&1 \
      | sed "s/$WATCH_DEVICE_ID/<watch>/g" >> "$INSTALL_LOG"; then
    echo "Watch install OK."
  else
    echo "Watch install skipped or failed (see $INSTALL_LOG); the Watch app on the iPhone can install it." >&2
  fi
fi
# The working tree is installed, so the installed commit is unknown to the refresh fallback.
print -r -- dev > "$STATE_DIR/last-installed.$TAGWERK_BUNDLE_ID"
echo "Install OK: Tagwerk is on the device."
