#!/bin/zsh
# Shared test settings for app/test-all.sh, scripts/stress-audits.sh and scripts/sync-strings.sh.
# Sourced, not executed. Every checkout (main checkout or worktree) gets its own derived data folder and log folder.
# Simulators come from a small machine-wide pool ("Tagwerk Tests Slot 1" to "Tagwerk Tests Slot 3"): a test run takes
# a free slot for its whole duration and shuts the simulator down at the end, so the number of simulators (and with
# it memory and disk use) does not grow with the number of worktrees. At most one UI test stage runs on the machine at
# a time. A pool simulator is erased (app stores, containers, permissions) before each run, so data of an earlier run or
# another branch cannot break the test host.
#
# Environment overrides:
#   TAGWERK_TEST_SIMULATOR     simulator name or UDID to use instead of a pool slot (never shut down by the scripts)
#   TAGWERK_TEST_DERIVED_DATA  derived data folder for the app build
#   TAGWERK_TEST_LOG_DIR       log folder (the CI workflow sets it to find the logs for the artifact upload)
#   TAGWERK_KEEP_SIMULATOR=1   leave the pool simulator booted at the end of the run
#   TAGWERK_LOCK_DIR           folder of the machine-wide locks (default ~/Library/Developer/Tagwerk/locks)
#   TAGWERK_SIMULATOR_SLOTS    number of pool slots (default 3)
#   TAGWERK_SLOT_WAIT_SECONDS  how long to wait for a free slot before giving up with exit code 2 (default 1800)
#   TAGWERK_UI_LOCK_WAIT_SECONDS  how long to wait for the UI stage lock (default 3600)
#   TAGWERK_LOCK_POLL_SECONDS  polling interval while waiting for a lock (default 5)
#   TAGWERK_BOOT_TIMEOUT_SECONDS  how long the simulator may take to finish booting for the UI tests (default 600)
#   TAGWERK_SIMULATOR_QUIET    0 keeps all background services of the simulator running (default 1, see tagwerk_quiet_simulator)
#
# Sets: TAGWERK_CHECKOUT_KEY, TAGWERK_TEST_DERIVED, TAGWERK_TEST_LOG_DIR
# Provides: tagwerk_test_destination (prints the xcodebuild destination; takes a pool slot and creates its simulator if
#             needed),
#           tagwerk_prepare_unit_simulator (boots the simulator and stops unnecessary background services before unit tests),
#           tagwerk_prepare_ui_simulator (boots the simulator, stops the background services the tests do not need and grants the
#             UI test permissions),
#           tagwerk_quiet_simulator (stops those services in a booted simulator),
#           tagwerk_acquire_run_lock / tagwerk_release_run_lock (one test run per checkout),
#           tagwerk_acquire_simulator_slot / tagwerk_release_simulator_slot (pool slots, machine-wide),
#           tagwerk_acquire_ui_lock / tagwerk_release_ui_lock (one UI test stage on the machine),
#           tagwerk_cleanup_run (shuts the pool simulator down and releases all locks; scripts call it from
#             `trap tagwerk_cleanup_run EXIT`, plus `trap 'exit 130' INT` and `trap 'exit 143' TERM HUP` so that Ctrl-C and
#             termination run it too; the traps are set in the script itself because zsh runs an EXIT trap that a
#             function sets when the function returns),
#           tagwerk_checkout_key_for (the checkout key of a folder, also used by scripts/clean-test-env.sh)

# Device type of the pool simulators; the tests were written against this model.
TAGWERK_TEST_DEVICE_TYPE="iPhone 18 Pro"
TAGWERK_SIMULATOR_SLOTS="${TAGWERK_SIMULATOR_SLOTS:-3}"
TAGWERK_SLOT_WAIT_SECONDS="${TAGWERK_SLOT_WAIT_SECONDS:-1800}"
TAGWERK_UI_LOCK_WAIT_SECONDS="${TAGWERK_UI_LOCK_WAIT_SECONDS:-3600}"
TAGWERK_LOCK_POLL_SECONDS="${TAGWERK_LOCK_POLL_SECONDS:-5}"
TAGWERK_LOCK_DIR="${TAGWERK_LOCK_DIR:-$HOME/Library/Developer/Tagwerk/locks}"

# Stable key per checkout folder: folder name plus a short hash of the full path (worktree folders can share names).
tagwerk_checkout_key_for() {
  print -r -- "${1:t}-$(print -rn -- "$1" | /usr/bin/shasum | cut -c1-8)"
}

_tagwerk_repo_root="${${(%):-%x}:A:h:h}"
TAGWERK_CHECKOUT_KEY=$(tagwerk_checkout_key_for "$_tagwerk_repo_root")

TAGWERK_TEST_DERIVED="${TAGWERK_TEST_DERIVED_DATA:-$HOME/Library/Developer/Tagwerk/DerivedData-tests-$TAGWERK_CHECKOUT_KEY}"
TAGWERK_TEST_LOG_DIR="${TAGWERK_TEST_LOG_DIR:-${TMPDIR:-/tmp}/tagwerk-tests/$TAGWERK_CHECKOUT_KEY}"

# Prints the UDID of the available simulator with exactly this name (nothing if there is none). Prefers the newest runtime.
_tagwerk_simulator_udid() {
  local json_out
  json_out=$(xcrun simctl list devices available -j) || return 1
  print -rn -- "$json_out" | /usr/bin/python3 -c '
import json, sys
name = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    for device in devices[runtime]:
        if device["name"] == name:
            print(device["udid"])
            sys.exit(0)
' "$1"
}

# Prints the UDID of the simulator with this name and creates it from the default device type if it does not exist.
_tagwerk_find_or_create_simulator() {
  local simulator_name="$1" udid
  udid=$(_tagwerk_simulator_udid "$simulator_name") || return 1
  if [[ -z "$udid" ]]; then
    udid=$(xcrun simctl create "$simulator_name" "$TAGWERK_TEST_DEVICE_TYPE") || {
      echo "Could not create simulator \"$simulator_name\" ($TAGWERK_TEST_DEVICE_TYPE)" >&2
      return 1
    }
    echo "    created simulator \"$simulator_name\" ($udid)" >&2
  fi
  print -r -- "$udid"
}

# Erases the content and settings of a pool simulator, so every run starts without an app store, app container or
# permission left behind by an earlier run (possibly from another branch with a different data model). A booted simulator
# cannot be erased, so it is shut down first if the plain erase is refused. Only called for a pool slot this process holds.
_tagwerk_reset_pool_simulator() {
  local udid="$1"
  if ! xcrun simctl erase "$udid" > /dev/null 2>&1; then
    xcrun simctl shutdown "$udid" > /dev/null 2>&1 || true
    xcrun simctl erase "$udid" || {
      echo "Could not reset the pool simulator $udid" >&2
      return 1
    }
  fi
}

# Prints the destination for xcodebuild. Without TAGWERK_TEST_SIMULATOR it takes a free pool slot (waiting for one if
# all are in use, see tagwerk_acquire_simulator_slot) and prints the destination of its simulator "Tagwerk Tests Slot N",
# which is created from the default device type on first use and reset to a clean state (_tagwerk_reset_pool_simulator)
# before every run. A simulator chosen with TAGWERK_TEST_SIMULATOR is never reset. The slot stays taken until the process ends or calls
# tagwerk_release_simulator_slot, so call this from the main script, not from a background job.
tagwerk_test_destination() {
  local requested="${TAGWERK_TEST_SIMULATOR:-}"
  if [[ -n "$requested" ]]; then
    if [[ "$requested" =~ '^[0-9A-Fa-f-]{36}$' ]]; then
      print -r -- "platform=iOS Simulator,id=$requested"
    else
      print -r -- "platform=iOS Simulator,name=$requested"
    fi
    return 0
  fi

  local slot udid
  slot=$(tagwerk_acquire_simulator_slot) || return $?
  udid=$(_tagwerk_find_or_create_simulator "Tagwerk Tests Slot $slot") || return 1
  _tagwerk_reset_pool_simulator "$udid" || return 1
  print -r -- "platform=iOS Simulator,id=$udid"
}

# Background services of the iOS system that no UI test needs (launchd labels in the user domain of the simulator). A freshly booted
# iOS 27.2 simulator starts about 280 processes and keeps a 10-core Mac at a load of 50 to 60 for the first minutes; on the 3-core CI
# runner the load stayed at 300 to 540 during whole UI test runs and the tests failed with "Timed out while evaluating UI query".
# Per process CPU time after the boot (measured, see the commit message): the widget host (chronod) with about 23 widget extensions of
# the system apps, the wallpaper host (PosterBoard) with about 16 poster extensions, the advertising platform, Apple Intelligence
# context services, the Watch companion services and the news, fitness and health app helpers. Calendar and reminders access
# (calaccessd, remindd, eventkitsyncd), Contacts, the HealthKit daemon, notifications and the logging daemons stay untouched.
TAGWERK_SIMULATOR_IDLE_SERVICES=(
  com.apple.chronod com.apple.PosterBoard com.apple.contacts.postersyncd
  com.apple.amsengagementd
  com.apple.intelligenceplatformd com.apple.intelligenceflowd com.apple.intelligencecontextd com.apple.intelligencetasksd
  com.apple.fitnessintelligenced com.apple.fitnesscoachingd com.apple.healthappd
  com.apple.companionappd com.apple.companiond com.apple.companionmessagesd com.apple.companionfindlocallyd
  com.apple.NPKCompanionAgent com.apple.nanotimekitcompaniond com.apple.nanonewscd com.apple.nanomapscd
  com.apple.brook.brookcompaniond com.apple.bulletindistributord com.apple.pairedsyncd com.apple.security.otpaird
  com.apple.newsd com.apple.icloudmailagent com.apple.SafariBookmarksSyncAgent com.apple.gamed com.apple.homed
  com.apple.callintelligenced
)

# Services of the system domain of the simulator that no UI test needs. The push daemon (apsd) cannot reach the push service from
# a simulator without an Apple ID and retries the connection in a loop: in the CI diagnostics of a UI shard it wrote 638,000 of
# the 1.4 million log lines of ten minutes (about 1,000 a second), used 761 s of CPU time itself and kept the log daemon of the
# simulator (1,466 s) and of the host (845 s) busy. The app uses local notifications only (usernotificationsd), no remote push.
TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES=(
  com.apple.apsd
)

# Stops the services of TAGWERK_SIMULATOR_IDLE_SERVICES (user domain) and TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES (system domain) in a
# booted simulator (launchctl bootout; the removed services are not started again for the rest of the boot, and their child
# processes end with them). One launchctl call per service, eight at a time. A service that is not there (not started yet, or
# gone already) is not an error. Prints the number of services that were stopped. Usage: tagwerk_quiet_simulator UDID
tagwerk_quiet_simulator() {
  local udid="$1" service stopped=0 results
  local -a targets
  [[ "${TAGWERK_SIMULATOR_QUIET:-1}" != "0" ]] || return 0
  for service in "${TAGWERK_SIMULATOR_IDLE_SERVICES[@]}"; do targets+=("user/501/$service"); done
  for service in "${TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES[@]}"; do targets+=("system/$service"); done
  results=$(print -rl -- "${targets[@]}" \
    | xargs -P 8 -I {} /bin/sh -c 'xcrun simctl spawn "$1" launchctl bootout "$2" > /dev/null 2>&1 && echo stopped' sh "$udid" {})
  stopped=$(print -r -- "$results" | grep -c '^stopped$' || true)
  print -r -- "$stopped"
}

# Tracks the simulator UDID already booted and quieted in this run so consecutive unit and UI stages do not boot twice.
_TAGWERK_QUIETED_SIMULATOR_UDID=""

# Boots SIMULATOR and stops unnecessary background services during and after boot.
# Usage: _tagwerk_boot_and_quiet_simulator SIMULATOR_UDID
_tagwerk_boot_and_quiet_simulator() {
  local simulator="$1"
  if [[ -n "$simulator" && "${_TAGWERK_QUIETED_SIMULATOR_UDID:-}" == "$simulator" ]]; then
    return 0
  fi
  local boot_limit="${TAGWERK_BOOT_TIMEOUT_SECONDS:-600}" started=$SECONDS boot_status=0 boot_attempt stopped_early
  # Two attempts: right after the start of a CI runner the simulator runtime can still be missing (run 48539158618, UI shard 3:
  # the simulator was created on iOS 27.2, then the boot failed with "cannot determine the runtime bundle" and simctl listed every
  # iOS 27.2 device as "unavailable, runtime profile not found"). Only that case is tried again, after a pause for the runtime to
  # be mounted; any other failure ends the preparation at once.
  for boot_attempt in 1 2; do
    boot_status=0
    echo "    simulator $simulator: booting (limit $boot_limit s)"
    # A boot that hangs is reported like a bootstatus that hangs (an already booted simulator answers with an error, which is fine).
    _tagwerk_run_limited "$boot_limit" xcrun simctl boot "$simulator" 2> /dev/null || boot_status=$?
    if (( boot_status == 124 )); then
      echo "Simulator $simulator did not accept the boot command within $boot_limit s" >&2
      xcrun simctl list devices >&2 || true
      return 1
    fi
    # The services go as early as possible: most of them start during the boot, and the boot is where the load peaks.
    stopped_early=$(tagwerk_quiet_simulator "$simulator")
    boot_status=0
    # bootstatus -b waits until the boot has finished and shows its progress; a simulator that never gets there is a failure with
    # a message, not a silent wait until the step limit of the CI job (bootstatus itself has no time limit).
    _tagwerk_run_limited "$boot_limit" xcrun simctl bootstatus "$simulator" -b || boot_status=$?
    if (( boot_status == 0 )); then
      break
    elif (( boot_status == 124 )); then
      echo "Simulator $simulator did not finish booting within $boot_limit s" >&2
      xcrun simctl list devices >&2 || true
      return 1
    fi
    echo "Simulator $simulator: bootstatus ended with status $boot_status; the simulator is not usable" >&2
    xcrun simctl list devices >&2 || true
    if (( boot_attempt == 1 )) && _tagwerk_simulator_runtime_missing "$simulator"; then
      local settle="${TAGWERK_RUNTIME_SETTLE_SECONDS:-60}"
      echo "    simulator $simulator: its runtime is not available yet; waiting $settle s and booting once more" >&2
      sleep "$settle"
      xcrun simctl runtime list >&2 || true
      continue
    fi
    return 1
  done
  echo "    simulator $simulator: ready after $(( SECONDS - started )) s"
  if [[ "${TAGWERK_SIMULATOR_QUIET:-1}" != "0" ]]; then
    # A second pass catches the services that started after the first one.
    echo "    simulator $simulator: stopped $stopped_early background services during the boot and $(tagwerk_quiet_simulator "$simulator") after it"
  fi
  _TAGWERK_QUIETED_SIMULATOR_UDID="$simulator"
}

# Boots the simulator of the destination and quiets its unnecessary background daemons before hosted unit tests.
# Without this step, a raw iOS 27.2 simulator launches ~280 background processes (including apsd, chronod, PosterBoard)
# that drove 3-core CI runners to load averages of 377-622 during the fast unit-test stage.
# Usage: tagwerk_prepare_unit_simulator DESTINATION
tagwerk_prepare_unit_simulator() {
  local destination="$1" simulator
  simulator="${destination##*id=}"
  if [[ "$destination" != *"id="* ]]; then
    simulator=$(_tagwerk_simulator_udid "${destination##*name=}") || return 1
  fi
  if [[ -z "$simulator" ]]; then
    echo "Could not resolve the simulator for unit tests" >&2
    return 1
  fi
  _tagwerk_boot_and_quiet_simulator "$simulator"
}

# Boots the simulator of the destination and grants calendar and reminders access to the app, so no system dialog can
# interrupt a UI test. The simulator stays booted until the end of the run (tagwerk_cleanup_run). Usage: tagwerk_prepare_ui_simulator DESTINATION PROJECT_PATH
tagwerk_prepare_ui_simulator() {
  local destination="$1" project="$2" simulator bundle_id
  simulator="${destination##*id=}"
  if [[ "$destination" != *"id="* ]]; then
    simulator=$(_tagwerk_simulator_udid "${destination##*name=}") || return 1
  fi
  echo "    resolving the bundle ID (limit 180 s)"
  local build_settings_file
  build_settings_file=$(mktemp "${TMPDIR:-/tmp}/tagwerk-build-settings.XXXXXX")
  _tagwerk_run_limited 180 /bin/sh -c 'exec xcodebuild -project "$1" -scheme Tagwerk -showBuildSettings > "$2" 2> /dev/null' sh "$project" "$build_settings_file" || true
  bundle_id=$(sed -nE 's/^ *PRODUCT_BUNDLE_IDENTIFIER = (.*)$/\1/p' "$build_settings_file" | head -n 1)
  rm -f "$build_settings_file"
  if [[ -z "$simulator" || -z "$bundle_id" ]]; then
    echo "Could not resolve the simulator or the bundle ID" >&2
    return 1
  fi
  _tagwerk_boot_and_quiet_simulator "$simulator" || return 1
  local service
  for service in calendar reminders; do
    # Right after a slow boot the privacy service of the simulator can take minutes to answer (seen on CI: more than 120 s
    # after a 168 s boot). Two attempts with a generous limit each, so a slow service is waited for and a stuck one fails
    # with a message instead of hanging until the step limit.
    local grant_limit="${TAGWERK_PRIVACY_TIMEOUT_SECONDS:-240}" attempt granted=0
    for attempt in 1 2; do
      echo "    simulator $simulator: granting $service access to $bundle_id (attempt $attempt, limit $grant_limit s)"
      if _tagwerk_run_limited "$grant_limit" xcrun simctl privacy "$simulator" grant "$service" "$bundle_id"; then
        granted=1
        break
      fi
      echo "    simulator $simulator: granting $service access did not finish (attempt $attempt)" >&2
    done
    if (( ! granted )); then
      echo "Could not grant $service access to $bundle_id on $simulator" >&2
      return 1
    fi
  done
}

# True when simctl lists the simulator UDID as unavailable because its runtime cannot be found (the runtime image is not mounted).
# Usage: _tagwerk_simulator_runtime_missing UDID
_tagwerk_simulator_runtime_missing() {
  xcrun simctl list devices 2> /dev/null | grep -F "($1)" | grep -qF "runtime profile not found"
}

# Runs a command with a time limit (macOS has no timeout command). Returns the status of the command, or 124 when the limit was
# reached (TERM first, KILL after two seconds). Usage: _tagwerk_run_limited SECONDS COMMAND...
_tagwerk_run_limited() {
  local limit="$1"
  shift
  /usr/bin/python3 -I -c '
import os, signal, subprocess, sys

limit = float(sys.argv[1])
cmd = sys.argv[2:]
try:
    proc = subprocess.Popen(cmd, start_new_session=True)
except FileNotFoundError:
    sys.exit(127)

def forward(signum, _frame):
    try:
        os.killpg(proc.pid, signum)
    except OSError:
        pass
    sys.exit(128 + signum)

signal.signal(signal.SIGTERM, forward)
signal.signal(signal.SIGINT, forward)

try:
    rc = proc.wait(timeout=limit)
    sys.exit(128 - rc if rc < 0 else rc)
except subprocess.TimeoutExpired:
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except OSError:
        pass
    try:
        proc.wait(timeout=2)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.wait()
    sys.exit(124)
' "$limit" "$@"
}

_tagwerk_lstart_of() {
  ps -o lstart= -p "$1" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' || true
}

_tagwerk_lock_is_live() {
  local lock="$1" holder modified expected_lstart actual_lstart
  [[ -d "$lock" ]] || return 1
  holder=$(cat "$lock/pid" 2>/dev/null || true)
  if [[ -z "$holder" ]]; then
    modified=$(stat -f %m "$lock" 2>/dev/null || date +%s)
    (( $(date +%s) - modified < 10 )) && return 0
    return 1
  fi
  [[ "$holder" =~ '^[1-9][0-9]*$' ]] || return 1
  kill -0 "$holder" 2>/dev/null || return 1
  if [[ -f "$lock/lstart" ]]; then
    expected_lstart=$(cat "$lock/lstart" 2>/dev/null || true)
    # The owner creates the file before it writes the start time into it; an empty file is an owner that is still starting.
    [[ -z "$expected_lstart" ]] && return 0
    actual_lstart=$(_tagwerk_lstart_of "$holder")
    [[ -n "$actual_lstart" && "$expected_lstart" == "$actual_lstart" ]] || return 1
  fi
  return 0
}

_tagwerk_write_lock_owner() {
  local lock="$1"
  print -r -- "$$" > "$lock/pid"
  _tagwerk_lstart_of "$$" > "$lock/lstart" || true
}

# One test run per checkout: two runs would share the simulator and the derived data folder. The lock is a folder that
# holds the process ID of its owner; a lock whose owner no longer exists (crashed run) is taken over with a message.
# Returns 2 when another run is active. Callers release the lock with `trap tagwerk_release_run_lock EXIT`.
tagwerk_acquire_run_lock() {
  mkdir -p "$TAGWERK_TEST_LOG_DIR"
  local lock="$TAGWERK_TEST_LOG_DIR/run.lock" reap="$TAGWERK_TEST_LOG_DIR/run.lock.reap" holder reap_mod
  if ! mkdir "$lock" 2>/dev/null; then
    if ! mkdir "$reap" 2>/dev/null; then
      reap_mod=$(stat -f %m "$reap" 2>/dev/null || date +%s)
      if (( $(date +%s) - reap_mod >= 30 )); then
        rm -rf "$reap" 2>/dev/null || true
        mkdir "$reap" 2>/dev/null || return 2
      else
        echo "Another test run is starting in this checkout; wait for it to finish (lock: $lock)." >&2
        return 2
      fi
    fi
    if [[ -d "$lock" ]] && _tagwerk_lock_is_live "$lock"; then
      holder=$(cat "$lock/pid" 2>/dev/null || true)
      rmdir "$reap" 2>/dev/null || true
      if [[ -n "$holder" ]]; then
        echo "Another test run (process $holder) is active in this checkout; wait for it to finish (lock: $lock)." >&2
      else
        echo "Another test run is starting in this checkout; wait for it to finish (lock: $lock)." >&2
      fi
      return 2
    fi
    holder=$(cat "$lock/pid" 2>/dev/null || true)
    if [[ -d "$lock" ]]; then
      echo "Taking over the stale test run lock (process ${holder:-unknown} no longer exists)." >&2
      rm -rf "$lock"
    fi
    if ! mkdir "$lock" 2>/dev/null; then
      rmdir "$reap" 2>/dev/null || true
      return 2
    fi
    _tagwerk_write_lock_owner "$lock"
    rmdir "$reap" 2>/dev/null || true
    return 0
  fi
  _tagwerk_write_lock_owner "$lock"
}

# Removes the lock if this process owns it.
tagwerk_release_run_lock() {
  local lock="$TAGWERK_TEST_LOG_DIR/run.lock"
  if [[ "$(cat "$lock/pid" 2>/dev/null || true)" == "$$" ]]; then
    rm -rf "$lock"
  fi
}

# Takes the lock folder <lock> for this process: the folder holds the process ID of its owner. Returns 0 when the lock
# is taken and 1 when another live process holds it. A lock whose owner no longer exists (crashed run) is taken over
# with a message; a lock folder without a process ID file younger than 10 seconds belongs to an owner that is still
# starting and counts as held.
_tagwerk_try_lock() {
  local lock="$1" reap="${1}.reap" holder reap_mod
  mkdir -p "${lock:h}" || return 1
  if ! mkdir "$lock" 2>/dev/null; then
    if ! mkdir "$reap" 2>/dev/null; then
      reap_mod=$(stat -f %m "$reap" 2>/dev/null || date +%s)
      if (( $(date +%s) - reap_mod >= 30 )); then
        rm -rf "$reap" 2>/dev/null || true
        mkdir "$reap" 2>/dev/null || return 1
      else
        return 1
      fi
    fi
    if [[ -d "$lock" ]] && _tagwerk_lock_is_live "$lock"; then
      rmdir "$reap" 2>/dev/null || true
      return 1
    fi
    holder=$(cat "$lock/pid" 2>/dev/null || true)
    if [[ -d "$lock" ]]; then
      echo "Taking over the stale lock ${lock:t} (process ${holder:-unknown} no longer exists)." >&2
      rm -rf "$lock"
    fi
    if ! mkdir "$lock" 2>/dev/null; then
      rmdir "$reap" 2>/dev/null || true
      return 1
    fi
    _tagwerk_write_lock_owner "$lock"
    rmdir "$reap" 2>/dev/null || true
    return 0
  fi
  _tagwerk_write_lock_owner "$lock"
}

# Removes the lock folder <lock> if this process owns it.
_tagwerk_release_lock() {
  local lock="$1"
  if [[ "$(cat "$lock/pid" 2>/dev/null || true)" == "$$" ]]; then
    rm -rf "$lock"
  fi
}

# Takes a free pool slot and prints its number (1 to TAGWERK_SIMULATOR_SLOTS). A slot is a lock folder in
# TAGWERK_LOCK_DIR, so it is shared by all checkouts of the machine. When all slots are in use the call waits (a message
# names the holders) for at most TAGWERK_SLOT_WAIT_SECONDS and then returns 2. A process that already holds a slot gets
# the same one again.
tagwerk_acquire_simulator_slot() {
  local slot holders deadline=$(( SECONDS + TAGWERK_SLOT_WAIT_SECONDS )) announced=0
  for slot in {1..$TAGWERK_SIMULATOR_SLOTS}; do
    if [[ "$(cat "$TAGWERK_LOCK_DIR/slot-$slot.lock/pid" 2>/dev/null || true)" == "$$" ]]; then
      print -r -- "$slot"
      return 0
    fi
  done
  while true; do
    for slot in {1..$TAGWERK_SIMULATOR_SLOTS}; do
      if _tagwerk_try_lock "$TAGWERK_LOCK_DIR/slot-$slot.lock"; then
        print -r -- "$slot"
        return 0
      fi
    done
    if (( SECONDS >= deadline )); then
      echo "No simulator slot became free within $TAGWERK_SLOT_WAIT_SECONDS s (locks: $TAGWERK_LOCK_DIR)." >&2
      return 2
    fi
    if (( ! announced )); then
      holders=""
      for slot in {1..$TAGWERK_SIMULATOR_SLOTS}; do
        holders+=" $(cat "$TAGWERK_LOCK_DIR/slot-$slot.lock/pid" 2>/dev/null || true)"
      done
      echo "All $TAGWERK_SIMULATOR_SLOTS simulator slots are in use (processes:$holders); waiting up to $(( TAGWERK_SLOT_WAIT_SECONDS / 60 )) min for a free one." >&2
      announced=1
    fi
    sleep "$TAGWERK_LOCK_POLL_SECONDS"
  done
}

# Prints the numbers of the pool slots this process holds, one per line.
_tagwerk_own_slots() {
  local slot
  for slot in {1..$TAGWERK_SIMULATOR_SLOTS}; do
    if [[ "$(cat "$TAGWERK_LOCK_DIR/slot-$slot.lock/pid" 2>/dev/null || true)" == "$$" ]]; then
      print -r -- "$slot"
    fi
  done
}

# Gives the pool slots of this process back (the simulators are not touched).
tagwerk_release_simulator_slot() {
  local slot
  for slot in $(_tagwerk_own_slots); do
    _tagwerk_release_lock "$TAGWERK_LOCK_DIR/slot-$slot.lock"
  done
}

# Shuts down the simulators of the pool slots this process holds. Never touches other simulators, so simulators of
# other runs and a simulator chosen with TAGWERK_TEST_SIMULATOR keep running.
tagwerk_shutdown_pool_simulator() {
  local slot udid
  for slot in $(_tagwerk_own_slots); do
    udid=$(_tagwerk_simulator_udid "Tagwerk Tests Slot $slot" 2>/dev/null || true)
    [[ -n "$udid" ]] || continue
    # A simulator that is not booted answers with an error; that is the state we want.
    xcrun simctl shutdown "$udid" > /dev/null 2>&1 || true
  done
}

# Only one UI test stage runs on the machine at a time: UI tests are the main load and several at once make each other
# flaky. Waits up to TAGWERK_UI_LOCK_WAIT_SECONDS and then returns 2. A process that holds the lock keeps it.
tagwerk_acquire_ui_lock() {
  local lock="$TAGWERK_LOCK_DIR/ui-stage.lock" deadline=$(( SECONDS + TAGWERK_UI_LOCK_WAIT_SECONDS )) announced=0 next_notice=0
  if [[ "$(cat "$lock/pid" 2>/dev/null || true)" == "$$" ]]; then return 0; fi
  while ! _tagwerk_try_lock "$lock"; do
    if (( SECONDS >= deadline )); then
      echo "The UI test stage lock did not become free within $TAGWERK_UI_LOCK_WAIT_SECONDS s (process $(cat "$lock/pid" 2>/dev/null || true), lock: $lock)." >&2
      return 2
    fi
    if (( ! announced )); then
      echo "Another UI test stage (process $(cat "$lock/pid" 2>/dev/null || true)) is running; waiting up to $(( TAGWERK_UI_LOCK_WAIT_SECONDS / 60 )) min for it to finish." >&2
      announced=1
      next_notice=$(( SECONDS + 300 ))
    elif (( SECONDS >= next_notice )); then
      echo "Still waiting for the UI test stage lock (process $(cat "$lock/pid" 2>/dev/null || true), $(( deadline - SECONDS )) s left)." >&2
      next_notice=$(( SECONDS + 300 ))
    fi
    sleep "$TAGWERK_LOCK_POLL_SECONDS"
  done
}

tagwerk_release_ui_lock() {
  _tagwerk_release_lock "$TAGWERK_LOCK_DIR/ui-stage.lock"
}

# Everything a test run holds: the UI stage lock, the pool simulator (shut down unless TAGWERK_KEEP_SIMULATOR is set),
# the pool slot and the per-checkout run lock. Safe to call more than once. Use it as the EXIT trap of the script.
tagwerk_cleanup_run() {
  tagwerk_release_ui_lock
  if [[ -z "${TAGWERK_KEEP_SIMULATOR:-}" ]]; then
    tagwerk_shutdown_pool_simulator
  fi
  tagwerk_release_simulator_slot
  tagwerk_release_run_lock
}
