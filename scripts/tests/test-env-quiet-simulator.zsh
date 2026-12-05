#!/bin/zsh
# Tests for tagwerk_quiet_simulator in scripts/test-env.sh (run: zsh scripts/tests/test-env-quiet-simulator.zsh).
# xcrun is replaced by a stub that records its arguments, so no simulator is touched. The checks cover that every service of
# TAGWERK_SIMULATOR_IDLE_SERVICES is removed from the user domain and every service of TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES from
# the system domain of the given simulator, that services which are not there are not an error, that the services calendar and reminders access depend on are not on the list, and that
# TAGWERK_SIMULATOR_QUIET=0 switches the function off.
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
# `simctl spawn UDID launchctl bootout DOMAIN/LABEL` succeeds for every label except the ones listed in STUB_MISSING_LABELS
# (launchctl answers with an error for a service that is not loaded).
cat > "$STUB_BIN/xcrun" <<'STUB'
#!/bin/zsh
print -r -- "$*" >> "$STUB_XCRUN_CALLS"
if [[ "$1 $2 $4 $5" == "simctl spawn launchctl bootout" ]]; then
  label="${6#user/501/}"; label="${label#system/}"
  [[ " ${STUB_MISSING_LABELS:-} " != *" $label "* ]] || exit 3
fi
exit 0
STUB
chmod +x "$STUB_BIN/xcrun"
export PATH="$STUB_BIN:$PATH"
export STUB_XCRUN_CALLS="$WORK_DIR/xcrun-calls.txt"

export TAGWERK_LOCK_DIR="$WORK_DIR/locks" TAGWERK_TEST_LOG_DIR="$WORK_DIR/logs" TAGWERK_TEST_DERIVED_DATA="$WORK_DIR/derived"
source "$ROOT/scripts/test-env.sh"

user_count=${#TAGWERK_SIMULATOR_IDLE_SERVICES[@]}
system_count=${#TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES[@]}
service_count=$(( user_count + system_count ))

print -- "-- every service of the list is removed from the simulator"
: > "$STUB_XCRUN_CALLS"; unset STUB_MISSING_LABELS TAGWERK_SIMULATOR_QUIET
stopped=$(tagwerk_quiet_simulator UDID-1)
check "the list is not empty" "1" "$(( service_count > 0 ))"
check "the number of stopped services is printed" "$service_count" "$stopped"
check "one bootout call per user domain service" "$user_count" "$(grep -c '^simctl spawn UDID-1 launchctl bootout user/501/com\.apple\.' "$STUB_XCRUN_CALLS")"
check "one bootout call per system domain service" "$system_count" "$(grep -c '^simctl spawn UDID-1 launchctl bootout system/com\.apple\.' "$STUB_XCRUN_CALLS")"
check "no other simulator call" "0" "$(grep -vcE '^simctl spawn UDID-1 launchctl bootout (user/501|system)/' "$STUB_XCRUN_CALLS" || true)"
check "every service is called once" "$service_count" "$(sed -E 's#.*bootout ##' "$STUB_XCRUN_CALLS" | sort -u | wc -l | tr -d ' ')"
check "the push daemon is stopped in the system domain" "1" "$(grep -c 'bootout system/com\.apple\.apsd$' "$STUB_XCRUN_CALLS")"

print -- "-- a service that is not there is not an error"
: > "$STUB_XCRUN_CALLS"
export STUB_MISSING_LABELS="com.apple.chronod com.apple.PosterBoard"
stopped=$(tagwerk_quiet_simulator UDID-2); rc=$?
check "the call succeeds" "0" "$rc"
check "only the services that were there are counted" "$(( service_count - 2 ))" "$stopped"
check "all services are still tried" "$service_count" "$(grep -cE 'bootout (user/501|system)/' "$STUB_XCRUN_CALLS")"
unset STUB_MISSING_LABELS

print -- "-- the services calendar and reminders depend on stay"
for label in com.apple.calaccessd com.apple.remindd com.apple.eventkitsyncd com.apple.CalendarAgent com.apple.healthd com.apple.diagnosticd \
  com.apple.logd com.apple.usernotificationsd com.apple.contactsd com.apple.tccd com.apple.SpringBoard com.apple.backboardd; do
  check "$label is not on the list" "0" "$(( ${TAGWERK_SIMULATOR_IDLE_SERVICES[(Ie)$label]} + ${TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES[(Ie)$label]} ))"
done
check "no label is listed twice" "$service_count" "$(print -rl -- "${TAGWERK_SIMULATOR_IDLE_SERVICES[@]}" "${TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES[@]}" | sort -u | wc -l | tr -d ' ')"
check "every label is in the system namespace" "$service_count" "$(print -rl -- "${TAGWERK_SIMULATOR_IDLE_SERVICES[@]}" "${TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES[@]}" | grep -c '^com\.apple\.[A-Za-z0-9.]*$')"

print -- "-- TAGWERK_SIMULATOR_QUIET=0 keeps everything running"
: > "$STUB_XCRUN_CALLS"
stopped=$(TAGWERK_SIMULATOR_QUIET=0 tagwerk_quiet_simulator UDID-3)
check "nothing is printed" "" "$stopped"
check "no simctl call at all" "0" "$(wc -l < "$STUB_XCRUN_CALLS" | tr -d ' ')"

if (( failures > 0 )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
