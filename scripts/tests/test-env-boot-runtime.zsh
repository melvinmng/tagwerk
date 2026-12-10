#!/bin/zsh
# Tests for the boot of tagwerk_prepare_ui_simulator in scripts/test-env.sh (run: zsh scripts/tests/test-env-boot-runtime.zsh).
# xcrun and xcodebuild are replaced by stubs, so no simulator is touched. The checks cover that a boot which fails while simctl lists
# the simulator as "unavailable, runtime profile not found" is tried once more after the pause, that the simulator is then prepared
# as usual, that a boot failure with the runtime present is not tried again, and that a runtime which stays missing fails after the
# second attempt.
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
# `simctl bootstatus` fails with status 2 for the first STUB_BOOT_FAILURES calls. While it has failed fewer than STUB_RUNTIME_MISSING
# times, `simctl list devices` lists the simulator as unavailable because its runtime profile is not found.
cat > "$STUB_BIN/xcrun" <<'STUB'
#!/bin/zsh
print -r -- "$*" >> "$STUB_XCRUN_CALLS"
bootstatus_calls=$(grep -c '^simctl bootstatus ' "$STUB_XCRUN_CALLS")
case "$*" in
  "simctl bootstatus "*)
    if (( bootstatus_calls <= ${STUB_BOOT_FAILURES:-0} )); then
      print -u2 "Unable to boot device because we cannot determine the runtime bundle."
      exit 2
    fi ;;
  "simctl list devices")
    failed=$(( bootstatus_calls < ${STUB_BOOT_FAILURES:-0} ? bootstatus_calls : ${STUB_BOOT_FAILURES:-0} ))
    if (( failed <= ${STUB_RUNTIME_MISSING:-0} && ${STUB_RUNTIME_MISSING:-0} > 0 )); then
      print "Tagwerk Tests Slot 1 (UDID-1) (Shutdown) (unavailable, runtime profile not found using \"System\" match policy)"
    else
      print "Tagwerk Tests Slot 1 (UDID-1) (Shutdown)"
    fi ;;
esac
exit 0
STUB
cat > "$STUB_BIN/xcodebuild" <<'STUB'
#!/bin/zsh
print "    PRODUCT_BUNDLE_IDENTIFIER = local.tagwerk.app"
STUB
chmod +x "$STUB_BIN/xcrun" "$STUB_BIN/xcodebuild"
export PATH="$STUB_BIN:$PATH"
export STUB_XCRUN_CALLS="$WORK_DIR/xcrun-calls.txt"

export TAGWERK_LOCK_DIR="$WORK_DIR/locks" TAGWERK_TEST_LOG_DIR="$WORK_DIR/logs" TAGWERK_TEST_DERIVED_DATA="$WORK_DIR/derived"
export TAGWERK_RUNTIME_SETTLE_SECONDS=0 TAGWERK_SIMULATOR_QUIET=0
source "$ROOT/scripts/test-env.sh"

prepare() { # prints the status of tagwerk_prepare_ui_simulator
  : > "$STUB_XCRUN_CALLS"
  local rc=0
  tagwerk_prepare_ui_simulator "platform=iOS Simulator,id=UDID-1" "$WORK_DIR/Tagwerk.xcodeproj" > "$WORK_DIR/out.txt" 2>&1 || rc=$?
  print -r -- "$rc"
}
count() { grep -c "$1" "$STUB_XCRUN_CALLS" || true; }

print -- "-- the runtime is missing in the first attempt: one more boot after the pause"
check "the preparation succeeds" "0" "$(STUB_BOOT_FAILURES=1 STUB_RUNTIME_MISSING=1 prepare)"
check "two boot attempts" "2" "$(count '^simctl bootstatus UDID-1 -b$')"
check "the runtimes are listed once for the log" "1" "$(count '^simctl runtime list$')"
check "the access is granted afterwards" "2" "$(count '^simctl privacy UDID-1 grant ')"
check "the reason of the second attempt is named" "1" "$(grep -c 'its runtime is not available yet' "$WORK_DIR/out.txt")"

print -- "-- a boot failure with the runtime present is not tried again"
check "the preparation fails" "1" "$(STUB_BOOT_FAILURES=1 STUB_RUNTIME_MISSING=0 prepare)"
check "one boot attempt" "1" "$(count '^simctl bootstatus UDID-1 -b$')"
check "no access is granted" "0" "$(count '^simctl privacy ')"

print -- "-- the runtime stays missing: the second attempt fails as well"
check "the preparation fails" "1" "$(STUB_BOOT_FAILURES=2 STUB_RUNTIME_MISSING=2 prepare)"
check "two boot attempts, no third" "2" "$(count '^simctl bootstatus UDID-1 -b$')"

print -- "-- a boot that succeeds at once"
check "the preparation succeeds" "0" "$(STUB_BOOT_FAILURES=0 STUB_RUNTIME_MISSING=0 prepare)"
check "one boot attempt" "1" "$(count '^simctl bootstatus UDID-1 -b$')"
check "no pause and no runtime list" "0" "$(count '^simctl runtime list$')"

if (( failures )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
