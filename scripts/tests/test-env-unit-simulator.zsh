#!/bin/zsh
# Tests for tagwerk_prepare_unit_simulator in scripts/test-env.sh (run: zsh scripts/tests/test-env-unit-simulator.zsh).
# Verifies that hosted unit tests boot and quiet the simulator without requesting Calendar/Reminders privacy grants,
# and that a subsequent UI test preparation in the same run reuses the already-booted simulator instead of booting twice.
set -u
ROOT="${0:A:h:h:h}"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

failures=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1"$'\n'"     expected: $2"$'\n'"     actual:   $3"; failures=$((failures + 1)); fi
}

STUB_BIN="$WORK_DIR/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/xcrun" <<'STUB'
#!/bin/zsh
print -r -- "$*" >> "$STUB_XCRUN_CALLS"
exit 0
STUB
cat > "$STUB_BIN/xcodebuild" <<'STUB'
#!/bin/zsh
print -r -- "xcodebuild $*" >> "$STUB_XCRUN_CALLS"
print "    PRODUCT_BUNDLE_IDENTIFIER = local.tagwerk.app"
STUB
chmod +x "$STUB_BIN/xcrun" "$STUB_BIN/xcodebuild"
export PATH="$STUB_BIN:$PATH"
export STUB_XCRUN_CALLS="$WORK_DIR/xcrun-calls.txt"
export TAGWERK_LOCK_DIR="$WORK_DIR/locks" TAGWERK_TEST_LOG_DIR="$WORK_DIR/logs" TAGWERK_TEST_DERIVED_DATA="$WORK_DIR/derived"

source "$ROOT/scripts/test-env.sh"

count() { grep -c "$1" "$STUB_XCRUN_CALLS" || true; }

: > "$STUB_XCRUN_CALLS"
tagwerk_prepare_unit_simulator "platform=iOS Simulator,id=UDID-UNIT" > "$WORK_DIR/out.txt" 2>&1
rc=$?
check "unit preparation succeeds" "0" "$rc"
check "boots the simulator once" "1" "$(count '^simctl boot UDID-UNIT$')"
check "waits for bootstatus once" "1" "$(count '^simctl bootstatus UDID-UNIT -b$')"
check "quiets background services during and after boot" "1" "$(( $(count '^simctl spawn UDID-UNIT launchctl bootout ') > 0 ))"
check "does not run xcodebuild -showBuildSettings" "0" "$(count '^xcodebuild ')"
check "does not grant calendar or reminders privacy" "0" "$(count '^simctl privacy ')"

tagwerk_prepare_ui_simulator "platform=iOS Simulator,id=UDID-UNIT" "$WORK_DIR/Tagwerk.xcodeproj" >> "$WORK_DIR/out.txt" 2>&1
rc=$?
check "subsequent UI preparation succeeds" "0" "$rc"
check "does not boot the already-booted simulator a second time" "1" "$(count '^simctl boot UDID-UNIT$')"
check "still grants calendar and reminders privacy for UI tests" "2" "$(count '^simctl privacy UDID-UNIT grant ')"

if (( failures )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
