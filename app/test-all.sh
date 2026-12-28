#!/bin/zsh
# Runs all test stages: every local Swift package under app/Packages, the app scheme, the watch build and the UI tests.
# Stops at the first failing stage and reports which one failed.
#
# Package tests run on the Mac (destination platform=macOS) where the package builds for macOS without conditional code,
# and in the iOS simulator otherwise; PACKAGE_TEST_PLATFORM below lists the choice per package. The app stage builds all
# packages for iOS in any case, so they stay compilable for the phone.
#
# The app and UI stages build once with "xcodebuild build-for-testing" and run the tests with "xcodebuild
# test-without-building" (the same arguments, the same DerivedData folder). The UI build runs before the UI stage lock is
# taken, so the lock only covers the test run. TAGWERK_BUILD_ONLY runs exactly the build half of every stage.
#
# Gate rule: CI (GitHub Actions, jobs "Tests (fast)" and "Tests (ui)") is the gate before a merge.
# Locally, run the fast stages after every commit (TAGWERK_SKIP_UI_TESTS=1) and, while working on a screen, only the
# UI test classes the change touches (TAGWERK_UI_ONLY). Long UI runs do not belong on this machine: a full UI run, a single
# class that takes minutes and every repetition series (TAGWERK_UI_REPEAT) go to GitHub Actions with scripts/ci-remote-test.py
# (README, "Tests auf GitHub Actions"). The full local UI run is only the fallback when CI is unavailable (GitHub outage,
# queue longer than 30 minutes).
#
# Environment overrides (unset means the local behaviour):
#   TAGWERK_SKIP_UI_TESTS=1    skip the UI test stage (fast local iterations)
#   TAGWERK_WATCH=1           generate the project with the watch targets (app/project-watch.yml). Not needed here: the stage
#                              "watch build" sets it for its own xcodegen run; the stages before it build the phone alone.
#   TAGWERK_DEVELOPER_DIR      Xcode developer directory instead of /Applications/Xcode.app
#   TAGWERK_ONLY_UI_TESTS=1    run only the UI test stage (no package stages, no app unit tests, no String Catalog check)
#   TAGWERK_TEST_RESULTS_DIR   folder for the .xcresult bundles: one per stage for the tests (<stage>.xcresult) and one for
#                              the build of a stage that builds separately (<stage>-build.xcresult)
#   TAGWERK_TEST_SIMULATOR     simulator name or UDID instead of a slot of the simulator pool (see scripts/test-env.sh)
#   TAGWERK_KEEP_SIMULATOR=1   leave the pool simulator booted at the end of the run (it is shut down otherwise)
#   TAGWERK_BUILD_ONLY=1       build, do not test: every stage that would run tests runs xcodebuild build-for-testing
#                              instead, with the same schemes, destination and derived data folders, so the build
#                              products are the ones a test run would produce. Used by CI to refresh the build cache
#                              after a merge. Combines with TAGWERK_SKIP_UI_TESTS and TAGWERK_ONLY_UI_TESTS to select
#                              the stages (packages and app, or only the UI test runner). The simulator is not
#                              booted, no permissions are granted, the String Catalog check is skipped, and the UI
#                              test selection variables below are ignored (they only choose which tests run).
#
# UI test selection (only affects the "app UI tests" stage):
#   TAGWERK_UI_TEST_SET        "full" (default): all UI tests; "pr": skips the tests listed in
#                              app/TagwerkUITests/nightly-only.txt (one test class or Class/testMethod per line,
#                              empty lines and lines starting with # are ignored). CI uses "pr" for pull requests
#                              and "full" for the nightly and manual runs.
#   TAGWERK_UI_ONLY            space-separated test classes or Class/testMethod entries to run (-only-testing);
#                              implies TAGWERK_ONLY_UI_TESTS=1 and takes precedence over TAGWERK_UI_TEST_SET
#   TAGWERK_UI_TEST_RETRIES    "1" (default when unset, locally and on GitHub for every run with tests): the tests that failed in the
#                              UI stage run once more, alone, in a second xcodebuild call (-only-testing, own log
#                              app-UI-tests-retry.log and result bundle); the stage is green when all of them pass the second time
#                              and red when one fails twice. At most 5 failed tests are retried: more is not a flake. The tests
#                              that only passed on the second attempt are listed under "RETRIED UI TESTS". When the first call
#                              could not reach the test runner and no test started, the whole selection runs once more instead.
#                              "0" or empty: no retry, for a local run that should show every wobbling test. UI stage only; the package and
#                              app unit stages never retry. The retry is a call of its own because xcodebuild's
#                              -retry-tests-on-failure did not repeat tests that failed an assertion (the runner process ends after the
#                              failure of a test with continueAfterFailure = false). A test is one unit for the retry however many failures
#                              it reports: an accessibility audit test collects the confirmed findings of all its screens and reports
#                              each as its own "error:" line when it ends (see AuditAllowlist.audit), so one run lists all findings;
#                              the test is still one failed test, and the retry runs it again as a whole.
#   TAGWERK_UI_REPEAT          N (a positive integer): run the selection of TAGWERK_UI_ONLY N times in a row (a repetition series for
#                              flaky tests; needs TAGWERK_UI_ONLY). Every repetition is a run of its own (log iteration-<n>.log and
#                              result bundle iteration-<n>.xcresult in the log and result folders; the bundle of a passing run is
#                              deleted), without retry and without stopping at the first failure, so every repetition counts. The
#                              stage is red when one repetition failed, when a repetition was stopped by the watchdog, or when the
#                              repetitions did not finish within TAGWERK_RUN_BUDGET_SECONDS (the loop stops before a repetition
#                              that would no longer fit and says how many were done). At the end the report of
#                              scripts/stress-report.py (runs, failed and aborted per test, audit timeouts) is printed and written to
#                              <log folder>/ui-repetition-report.txt. The retry of TAGWERK_UI_TEST_RETRIES does not apply.
#   TAGWERK_UI_REPEAT_OFFSET   number of repetitions that other jobs of a split series ran before this one (default 0): this run
#                              numbers its repetitions offset+1 to offset+N, so the logs of all jobs can be reported together
#   TAGWERK_UI_COLLECT         "collect" or "collect-all" (default: off) in a repetition run: audit collect mode like
#                              scripts/stress-audits.sh --collect / --collect-all (TEST_RUNNER_AUDIT_COLLECT_FILE per repetition:
#                              collect-<n>.txt; the audits do not fail, the report lists the findings)
#   TAGWERK_NIGHTLY_ONLY_FILE  alternative path of the nightly-only list (used by scripts/tests/test-all-ui-selection.zsh)
#   TAGWERK_UI_SHARD           "I/N" (for example 1/2): run only shard I of N of the UI test classes. The classes are read from the
#                              sources of the UI test target and distributed by their measured durations
#                              (scripts/ui-test-shards.py, app/TagwerkUITests/ui-test-durations.txt); the shards of one run
#                              together are the selection of TAGWERK_UI_TEST_SET. Excludes TAGWERK_UI_ONLY. CI runs one job per shard.
#
# Watchdog (every xcodebuild call runs under scripts/ui-watchdog.py): the log of the call is followed, the test progress
# (Test Case started/passed/failed) and a heartbeat go to stdout, and a call that stays silent or runs too long is stopped after
# diagnostics were written into the log folder (watchdog-<phase>-<time>/: ps, simctl, samples, simulator log). 0 switches a limit off.
#   TAGWERK_UI_SILENCE_SECONDS     seconds without a new log line before the UI test run is stopped (default 600)
#   TAGWERK_UI_MAX_SECONDS         run time limit of one UI test call, in seconds (default 0 = off: a full local run under load
#                                  takes well over an hour; CI sets 4500 for pull requests, 5100 otherwise)
#   TAGWERK_UI_QUERY_TIMEOUT_STREAK  number of tests in a row that fail with "Timed out while evaluating UI query" (and none passes in
#                                  between) before the UI test run is stopped (default 3, 0 = off). That state means the simulator or
#                                  the app no longer answers, and each further test would take about 5 minutes to fail the same way.
#   TAGWERK_STAGE_SILENCE_SECONDS  the same silence limit for builds and the other test calls (default 900)
#   TAGWERK_STAGE_MAX_SECONDS      run time limit of one build or other test call (default 0 = off; CI sets 1800 to 2700)
#   TAGWERK_RUN_BUDGET_SECONDS     time budget of the whole script, in seconds from its start (default 0 = off). Every xcodebuild call is
#                                  limited to what is left of it, so a slow run ends with its own diagnostics, logs and result bundles
#                                  before the limit of the CI step cuts it off (a step that hit its limit left a starved runner whose
#                                  next steps hung, and the job ended without logs: run 47409781710, shard 1, 100 minutes). A call
#                                  that would start with less than 30 s left fails at once, and the retry of failed UI tests is
#                                  skipped when less than 600 s are left (TAGWERK_MIN_CALL_BUDGET_SECONDS and
#                                  TAGWERK_MIN_RETRY_BUDGET_SECONDS change these two, for the script tests). CI sets the budget
#                                  5 minutes below the limit of the test step.
#   TAGWERK_HEARTBEAT_SECONDS      interval of the heartbeat line (default 300)
#   TAGWERK_BOOT_TIMEOUT_SECONDS   limit for the boot of the simulator before the UI tests (default 600, see scripts/test-env.sh)

set -euo pipefail

export DEVELOPER_DIR="${TAGWERK_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

SCRIPT_DIR="${0:A:h}"
CURRENT_STAGE="setup"
# Start of the run, for TAGWERK_RUN_BUDGET_SECONDS.
RUN_STARTED=$SECONDS

# Test target that contains the UI tests; -only-testing and -skip-testing entries are prefixed with it.
UI_TEST_TARGET="TagwerkUITests"

# Where the tests of each package run:
#   macos        xcodebuild test with the destination platform=macOS, no simulator needed; the package must declare
#                .macOS(...) in its Package.swift and build without conditional code for it
#   app-scheme   the package test target is part of the scheme Tagwerk (app/project.yml, "package: <Name>/<Name>Tests") and
#                runs in the simulator together with the app tests: one build graph and one DerivedData folder
#   simulator    xcodebuild test in the iOS simulator of the run (default for packages that are not listed)
#   AIKit needs the simulator: Sources/AIKit/ChatGPTLogin.swift imports UIKit (ASWebAuthenticationSession presentation).
typeset -A PACKAGE_TEST_PLATFORM
PACKAGE_TEST_PLATFORM=(
  TagwerkCore macos
  GitHubKit macos
  RemindersKit macos
  HealthBridge macos
  TagwerkFinance macos
  TagwerkTelemetry macos
  AIKit app-scheme
)
MACOS_DESTINATION="platform=macOS"

# Xcode embeds a copy of every SwiftPM resource bundle (<Package>_<Target>.bundle) in the test bundles and apps that use it,
# and Bundle.module looks at that copy first. With a DerivedData folder restored from the CI build cache, the copy step is
# not repeated when a resource file was added to the package after the cached build, so a test run reads the stale copy
# and does not find the new file (the Bible verse table was reported missing this way). Deleting the embedded copies before
# the build forces Xcode to copy the current bundle again; the cost is one small copy per bundle.
#
# App extensions embedded in the app (Tagwerk.app/PlugIns/*.appex) are different: Xcode copies the extension as one unit, and
# the incremental build does not notice that a bundle inside the copy is gone, so deleting only the bundle leaves the
# extension without it (TagwerkWidget then crashed at NSBundle.module in IntakeFormat.liters). The embedded extension is
# therefore deleted as a whole, which makes Xcode embed it again with all of its resource bundles.
#
# The state before the deletion is recorded in EMBEDDED_BUNDLES_BEFORE (paths relative to the products folder), and
# verify_embedded_resource_bundles checks after the build that every recorded bundle is back, so a missing bundle fails the
# stage with a clear message instead of crashing a test host later. Only apps and extensions are recorded: the UI scheme does
# not build the unit test bundles, so their copies stay absent until the next run of the app scheme, which is no error.
#
# Both helpers look only at the configuration folders of the platform the stage builds (second argument, a glob such as
# "*-iphonesimulator"; default: every folder). The restored cache also holds the products of the watch build
# (Debug-watchsimulator/TagwerkWatch.app), which the phone stages neither build nor need: recorded by the app scheme stage,
# they were reported missing after its build (pull request #419 after the watch app was merged).
typeset -a EMBEDDED_BUNDLES_BEFORE
EMBEDDED_BUNDLES_BEFORE=()

# Usage: remove_embedded_resource_bundles PRODUCTS_FOLDER [CONFIGURATION_FOLDER_GLOB]
remove_embedded_resource_bundles() {
  local products_folder="$1"
  local scope="$products_folder/${2:-*}/*"
  EMBEDDED_BUNDLES_BEFORE=()
  [[ -d "$products_folder" ]] || return 0
  local bundle
  while IFS= read -r bundle; do
    [[ -n "$bundle" ]] && EMBEDDED_BUNDLES_BEFORE+=("${bundle#$products_folder/}")
  done < <(find "$products_folder" -mindepth 2 -type d -name "*_*.bundle" -path "$scope" ! -path "*.xctest/*" \
    \( -path "*.app/*" -o -path "*.appex/*" \) -prune 2> /dev/null | sort)
  # Embedded extensions first, as a whole; their bundles are gone with them.
  find "$products_folder" -mindepth 3 -type d -name "*.appex" -path "$scope" -path "*.app/PlugIns/*" -prune \
    -exec rm -rf {} + 2> /dev/null || true
  find "$products_folder" -mindepth 2 -type d -name "*_*.bundle" -path "$scope" \
    \( -path "*.xctest/*" -o -path "*.app/*" -o -path "*.appex/*" \) -prune \
    -exec rm -rf {} + 2> /dev/null || true
}

# Succeeds when a recorded bundle (path relative to the products folder) is still part of the current sources. The restored
# DerivedData cache can hold bundles of targets or extensions that a pull request removed; they are recorded before the build
# but legitimately do not come back, so only bundles that are still declared are verified:
#   - A path inside <Name>.appex counts only while app/project.yml or app/project-watch.yml still declares the target <Name>.
#   - A bundle <Package>_<Target>.bundle of a local package (app/Packages/<Package>) counts only while its Package.swift
#     still names the target.
#   - For a package that is not a local one, the bundle counts while the package name still appears in app/project.yml or in
#     a local Package.swift (external dependency); a package that is mentioned nowhere any more was removed.
# Whatever cannot be shown to be removed stays verified, so Xcode dropping an existing bundle still fails the stage.
# Usage: resource_bundle_still_declared RELATIVE_PATH
resource_bundle_still_declared() {
  local relative_path="$1" extension_name bundle_name package_name target_name
  local project_spec="$SCRIPT_DIR/project.yml" watch_spec="$SCRIPT_DIR/project-watch.yml" packages_folder="$SCRIPT_DIR/Packages"
  if [[ "$relative_path" == *.appex/* ]]; then
    extension_name="${relative_path%%.appex/*}"
    extension_name="${extension_name:t}"
    grep -qE "^  ${extension_name}:" "$project_spec" "$watch_spec" 2> /dev/null || return 1
  fi
  bundle_name="${relative_path:t}"
  bundle_name="${bundle_name%.bundle}"
  [[ "$bundle_name" == *_* ]] || return 0
  package_name="${bundle_name%%_*}"
  target_name="${bundle_name#*_}"
  if [[ -d "$packages_folder/$package_name" ]]; then
    grep -qF "\"$target_name\"" "$packages_folder/$package_name/Package.swift" 2> /dev/null
    return $?
  fi
  grep -qE "(^|[^A-Za-z0-9_])${package_name}([^A-Za-z0-9_]|$)" "$project_spec" "$packages_folder"/*/Package.swift 2> /dev/null
}

# Fails when a resource bundle that was embedded before remove_embedded_resource_bundles is missing after the build, unless
# the bundle was removed from the sources (see resource_bundle_still_declared).
# Usage: verify_embedded_resource_bundles PRODUCTS_FOLDER
verify_embedded_resource_bundles() {
  local products_folder="$1" relative_path missing=()
  for relative_path in "${EMBEDDED_BUNDLES_BEFORE[@]}"; do
    [[ -d "$products_folder/$relative_path" ]] && continue
    if resource_bundle_still_declared "$relative_path"; then
      missing+=("$relative_path")
    else
      echo "    $relative_path is no longer declared in the sources and is not expected after the build"
    fi
  done
  (( ${#missing} == 0 )) && return 0
  echo "Resource bundles are missing after the build (they were embedded before it):" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "A target without its resource bundle crashes at Bundle.module. Delete $products_folder and run again." >&2
  return 1
}

# Prints the DerivedData folder Xcode uses for the package or project at the given path (xcodebuild without
# -derivedDataPath keeps one folder per path, named <Name>-<hash>, and records the path in its info.plist); nothing when
# there is none yet.
# Usage: default_derived_data_folder WORKSPACE_PATH
default_derived_data_folder() {
  local workspace_path="$1" info_plist recorded_path
  for info_plist in "$HOME"/Library/Developer/Xcode/DerivedData/*/info.plist(N); do
    recorded_path=$(/usr/bin/plutil -extract WorkspacePath raw -o - "$info_plist" 2> /dev/null) || continue
    if [[ "$recorded_path" == "$workspace_path" ]]; then
      print -r -- "${info_plist:h}"
      return 0
    fi
  done
}

# More failed UI tests than this are not retried: that is a broken change or a broken runner, not a flake.
MAX_RETRIED_UI_TESTS=5

# True when failed UI tests run once more: TAGWERK_UI_TEST_RETRIES is 1 or not set (see the header).
ui_retries_enabled() {
  [[ "${TAGWERK_UI_TEST_RETRIES-1}" == "1" ]]
}

# Fills UI_SELECTION_ARGS with the xcodebuild arguments that select UI tests from the environment (TAGWERK_UI_ONLY,
# TAGWERK_UI_TEST_SET) and checks TAGWERK_UI_TEST_RETRIES. Prints a one-line summary on stdout.
# Without any of these variables the array stays empty, so the UI stage runs every UI test once.
build_ui_selection_args() {
  UI_SELECTION_ARGS=()
  local test_set="${TAGWERK_UI_TEST_SET:-full}"
  local nightly_file="${TAGWERK_NIGHTLY_ONLY_FILE:-$SCRIPT_DIR/TagwerkUITests/nightly-only.txt}"
  local identifier line entries=0 summary

  case "$test_set" in
    pr|full) ;;
    *) echo "Invalid TAGWERK_UI_TEST_SET \"$test_set\" (expected \"pr\" or \"full\")" >&2; return 1 ;;
  esac
  case "${TAGWERK_UI_TEST_RETRIES-1}" in
    ""|0|1) ;;
    *) echo "Invalid TAGWERK_UI_TEST_RETRIES \"$TAGWERK_UI_TEST_RETRIES\" (expected empty, 0 or 1)" >&2; return 1 ;;
  esac

  if [[ -n "${TAGWERK_UI_REPEAT:-}" ]]; then
    if [[ ! "$TAGWERK_UI_REPEAT" =~ '^[1-9][0-9]*$' ]]; then
      echo "Invalid TAGWERK_UI_REPEAT \"$TAGWERK_UI_REPEAT\" (expected a positive integer)" >&2
      return 1
    fi
    if [[ -z "${TAGWERK_UI_ONLY:-}" ]]; then
      echo "TAGWERK_UI_REPEAT needs TAGWERK_UI_ONLY (a repetition series repeats a selection, not the whole set)" >&2
      return 1
    fi
    if [[ ! "${TAGWERK_UI_REPEAT_OFFSET:-0}" =~ '^[0-9]+$' ]]; then
      echo "Invalid TAGWERK_UI_REPEAT_OFFSET \"$TAGWERK_UI_REPEAT_OFFSET\" (expected a non-negative integer)" >&2
      return 1
    fi
  fi
  case "${TAGWERK_UI_COLLECT:-}" in
    ""|collect|collect-all) ;;
    *) echo "Invalid TAGWERK_UI_COLLECT \"$TAGWERK_UI_COLLECT\" (expected empty, collect or collect-all)" >&2; return 1 ;;
  esac
  if [[ -n "${TAGWERK_UI_COLLECT:-}" && -z "${TAGWERK_UI_REPEAT:-}" ]]; then
    echo "TAGWERK_UI_COLLECT needs TAGWERK_UI_REPEAT (collect mode belongs to a repetition run)" >&2
    return 1
  fi

  if [[ -n "${TAGWERK_UI_SHARD:-}" ]]; then
    if [[ -n "${TAGWERK_UI_ONLY:-}" ]]; then
      echo "TAGWERK_UI_SHARD and TAGWERK_UI_ONLY exclude each other" >&2
      return 1
    fi
    # Shards 1 to N-1 select their classes; the last shard skips the classes of all the others instead, so a class that the
    # source scan of scripts/ui-test-shards.py does not see still runs (in the last shard) and is never left out of every shard.
    local shard_classes shard_class shard_mode="shard" shard_flag="-only-testing"
    local shard_index="${TAGWERK_UI_SHARD%%/*}" shard_total="${TAGWERK_UI_SHARD##*/}"
    if [[ "$shard_index" == "$shard_total" && "$shard_total" =~ '^[0-9]+$' && "$shard_total" -gt 1 ]]; then
      shard_mode="others"
      shard_flag="-skip-testing"
    fi
    shard_classes=$(/usr/bin/python3 -I "$SCRIPT_DIR/../scripts/ui-test-shards.py" "$shard_mode" "$TAGWERK_UI_SHARD" \
      --tests-dir "$SCRIPT_DIR/TagwerkUITests" --nightly-only-file "$nightly_file" --set "$test_set") || return 1
    for shard_class in ${(f)shard_classes}; do
      UI_SELECTION_ARGS+=("$shard_flag:$UI_TEST_TARGET/$shard_class")
      entries=$((entries + 1))
    done
    # The nightly-only entries of the pull request set still apply inside the classes of the shard.
    if [[ "$test_set" == "pr" && -f "$nightly_file" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        identifier="${line//[[:space:]]/}"
        [[ -z "$identifier" || "$identifier" == \#* ]] && continue
        UI_SELECTION_ARGS+=("-skip-testing:$UI_TEST_TARGET/$identifier")
      done < "$nightly_file"
    fi
    summary="shard $TAGWERK_UI_SHARD of the $test_set set ($shard_flag for $entries test classes)"
  elif [[ -n "${TAGWERK_UI_ONLY:-}" ]]; then
    for identifier in ${=TAGWERK_UI_ONLY}; do
      if [[ ! "$identifier" =~ '^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$' ]]; then
        echo "Invalid TAGWERK_UI_ONLY entry \"$identifier\" (expected Class or Class/testMethod)" >&2
        return 1
      fi
      UI_SELECTION_ARGS+=("-only-testing:$UI_TEST_TARGET/$identifier")
      entries=$((entries + 1))
    done
    summary="only $entries selected entries (TAGWERK_UI_ONLY: ${=TAGWERK_UI_ONLY})"
  elif [[ "$test_set" == "pr" ]]; then
    if [[ ! -f "$nightly_file" ]]; then
      echo "TAGWERK_UI_TEST_SET=pr needs the nightly-only list, but $nightly_file does not exist" >&2
      return 1
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
      identifier="${line//[[:space:]]/}"
      [[ -z "$identifier" || "$identifier" == \#* ]] && continue
      if [[ ! "$identifier" =~ '^[A-Za-z0-9_]+(/[A-Za-z0-9_]+)?$' ]]; then
        echo "Invalid entry \"$identifier\" in $nightly_file (expected Class or Class/testMethod)" >&2
        return 1
      fi
      UI_SELECTION_ARGS+=("-skip-testing:$UI_TEST_TARGET/$identifier")
      entries=$((entries + 1))
    done < "$nightly_file"
    summary="pr set, $entries nightly-only entries skipped (${nightly_file:t})"
  else
    summary="full set"
  fi

  if [[ -n "${TAGWERK_UI_REPEAT:-}" ]]; then
    summary="$summary, $TAGWERK_UI_REPEAT repetition(s) from number $(( ${TAGWERK_UI_REPEAT_OFFSET:-0} + 1 )), no retry${TAGWERK_UI_COLLECT:+, audit mode $TAGWERK_UI_COLLECT}"
  elif ui_retries_enabled; then
    summary="$summary, one retry per failed test (up to $MAX_RETRIED_UI_TESTS tests)"
  fi
  echo "    UI tests: $summary"
}

# Lists the UI tests that failed in an attempt and passed in the last one, based on the logs of the attempts (first
# attempt first), under the heading "RETRIED UI TESTS". The list is also written to <report> (the CI workflow copies it
# into the job summary). Usage: report_retried_ui_tests REPORT LOG...
report_retried_ui_tests() {
  local report="$1"; shift
  local retried
  retried=$(/usr/bin/python3 -I "$SCRIPT_DIR/../scripts/ui-test-log.py" retried "$@") || retried=""

  {
    echo "RETRIED UI TESTS"
    # Not set when the functions are sourced alone (TAGWERK_SOURCE_ONLY).
    if [[ -n "${UI_RUNNER_RETRY_MARKER:-}" && -f "$UI_RUNNER_RETRY_MARKER" ]]; then
      echo "  - all tests of the selection: the test runner could not be reached in the first attempt"
    elif [[ -z "$retried" ]]; then
      echo "  none"
    elif [[ "$retried" == "UNPARSED" ]]; then
      echo "  The log reports failed attempts, but no test names could be read from it (log: $*)"
    else
      print -r -- "$retried" | sed 's/^/  - /'
    fi
  } | tee "$report"
}

# TAGWERK_UI_ONLY selects UI tests, so the other stages are skipped; combining it with the skip switch is a mistake.
if [[ -n "${TAGWERK_UI_ONLY:-}" ]]; then
  if [[ -n "${TAGWERK_SKIP_UI_TESTS:-}" ]]; then
    echo "TAGWERK_UI_ONLY and TAGWERK_SKIP_UI_TESTS exclude each other" >&2
    exit 1
  fi
  TAGWERK_ONLY_UI_TESTS=1
fi

# Restrict retries to transient SwiftPM diagnostics during scheme discovery, before any tests run.
transient_package_resolution_error() {
  grep -Fq 'Could not resolve package dependencies' "$1" &&
    grep -Eiq 'cannot change to .*Library/Caches/org[.]swift[.]swiftpm/repositories/.*: No such file or directory|Could not resolve host:|Temporary failure in name resolution|Connection timed out|Connection reset by peer|The network connection was lost' "$1"
}

# Resolves the scheme to test: "<Pkg>" if the package exposes a single product, else "<Pkg>-Package".
resolve_package_scheme() {
  local package_name="$1"
  local schemes_json list_errors
  list_errors=$(mktemp)
  local -a delays=(5 15)
  local attempt=1
  until schemes_json=$(xcodebuild -list -json 2> "$list_errors"); do
    echo "xcodebuild -list -json failed in $PWD while resolving the scheme of package $package_name:" >&2
    cat "$list_errors" >&2
    if [[ "${GITHUB_ACTIONS:-}" != true ]] || (( attempt > ${#delays} )) ||
        ! transient_package_resolution_error "$list_errors"; then
      rm -f "$list_errors"
      return 1
    fi
    echo "Retrying package resolution for $package_name in ${delays[attempt]} s (retry $attempt of ${#delays})." >&2
    sleep "${delays[attempt]}"
    (( ++attempt ))
  done
  rm -f "$list_errors"
  print -r -- "$schemes_json" | /usr/bin/python3 -c '
import json, sys
name = sys.argv[1]
try:
    schemes = json.load(sys.stdin)["workspace"]["schemes"]
except (ValueError, KeyError, TypeError) as error:
    sys.stderr.write("xcodebuild -list -json returned no usable scheme list for package %s (%s: %s)\n"
                     % (name, type(error).__name__, error))
    sys.exit(1)
print(name if name in schemes else name + "-Package")
' "$package_name"
}

# Sourced by scripts/tests/test-all-ui-selection.zsh and test-all-resource-bundles.zsh and test-all-package-scheme.zsh: only the functions above are needed, not the test run.
if [[ -n "${TAGWERK_SOURCE_ONLY:-}" ]]; then return 0; fi

# Phase of the last failed xcodebuild call ("build" or "test"), set by build_for_testing and run_tests.
FAILED_PHASE=""

# Reports the failing stage and stops the script.
stage_failed() {
  if [[ "$FAILED_PHASE" == "hang" ]]; then
    echo "HUNG in stage: $CURRENT_STAGE (stopped by the watchdog, diagnostics in $LOG_DIR/watchdog-*)" >&2
  elif [[ -n "${TAGWERK_BUILD_ONLY:-}" || "$FAILED_PHASE" == "build" ]]; then
    echo "BUILD FAILED in stage: $CURRENT_STAGE" >&2
  else
    echo "TESTS FAILED in stage: $CURRENT_STAGE" >&2
  fi
  exit 1
}

# Run the additional A/B sample only on the dedicated manual branch. Both invocations
# use this one runner, the same test script, synthetic data and UI selection.
if [[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch && "${GITHUB_REF_NAME:-}" == verify/quick-win-performance-sample \
      && -n "${TAGWERK_UI_ONLY:-}" && -z "${TAGWERK_SOURCE_ONLY:-}" ]]; then
  if [[ "${TAGWERK_SAMPLE_LABEL:-}" != baseline ]]; then
    sample_base=84023d55cd9997903527ffc6f9e0dd327172a7ce
    git -C "$SCRIPT_DIR/.." merge-base --is-ancestor "$sample_base" "$GITHUB_SHA"
    sample_folder=$(mktemp -d "$RUNNER_TEMP/tagwerk-perf.XXXXXXXX")
    git -C "$SCRIPT_DIR/.." archive "$sample_base" | tar -xf - -C "$sample_folder"
    for sample_file in test-all.sh TagwerkTests/PerformanceAuditBenchmarks.swift; do
      cp "$SCRIPT_DIR/$sample_file" "$sample_folder/app/$sample_file"
    done
    echo "TWPERF sample=baseline source=$sample_base runnerJob=$GITHUB_JOB"
    TAGWERK_SAMPLE_LABEL=baseline TAGWERK_TEST_LOG_DIR="$sample_folder/logs" \
      TAGWERK_TEST_RESULTS_DIR="$sample_folder/results" TAGWERK_TEST_DERIVED_DATA="$sample_folder/derived" \
      "$sample_folder/app/test-all.sh"
    [[ "$sample_folder" == "$RUNNER_TEMP"/tagwerk-perf.???????? ]] && rm -rf -- "$sample_folder"
    export TAGWERK_SAMPLE_LABEL=candidate
    echo "TWPERF sample=candidate source=$GITHUB_SHA runnerJob=$GITHUB_JOB"
  fi
fi

# Per-checkout derived data and logs, simulator from the machine-wide pool, so several checkouts can test at the same time.
source "$SCRIPT_DIR/../scripts/test-env.sh"
# One run per checkout; a second run would share the derived data folder.
tagwerk_acquire_run_lock || exit 2
WATCHDOG_PID=""
cleanup_all() {
  if [[ -n "${WATCHDOG_PID:-}" ]]; then
    kill -TERM "$WATCHDOG_PID" 2>/dev/null || true
    wait "$WATCHDOG_PID" 2>/dev/null || true
    WATCHDOG_PID=""
  fi
  tagwerk_cleanup_run
}
# At the end of the run (also after Ctrl-C or a termination signal) stop the active watchdog first, then release locks and
# shut down the pool simulator unless TAGWERK_KEEP_SIMULATOR=1.
trap cleanup_all EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
# Takes a free pool slot (waits up to 30 minutes, then exits with code 2); TAGWERK_TEST_SIMULATOR bypasses the pool.
DESTINATION=$(tagwerk_test_destination) || exit 2
LOG_DIR="$TAGWERK_TEST_LOG_DIR"
# The app stage builds here, so the String Catalog check can reuse its .stringsdata.
DERIVED="$TAGWERK_TEST_DERIVED"
mkdir -p "$LOG_DIR"
RESULTS_DIR="${TAGWERK_TEST_RESULTS_DIR:-}"
[[ -z "$RESULTS_DIR" ]] || mkdir -p "$RESULTS_DIR"
echo "==> setup: $DESTINATION, derived data $DERIVED"
if [[ -n "${TAGWERK_BUILD_ONLY:-}" ]]; then
  echo "    build only (TAGWERK_BUILD_ONLY): build-for-testing, no tests are run"
fi

# Fewest seconds a call may still be given; a retry of failed UI tests needs a meaningful amount of time to be worth starting.
MIN_CALL_BUDGET_SECONDS="${TAGWERK_MIN_CALL_BUDGET_SECONDS:-30}"
MIN_RETRY_BUDGET_SECONDS="${TAGWERK_MIN_RETRY_BUDGET_SECONDS:-600}"

# Prints the seconds that are left of TAGWERK_RUN_BUDGET_SECONDS, or nothing when there is no budget.
run_budget_left() {
  local budget="${TAGWERK_RUN_BUDGET_SECONDS:-0}"
  (( budget > 0 )) || return 0
  print -r -- $(( budget - (SECONDS - RUN_STARTED) ))
}

# Runs "xcodebuild VERB ARGS..." under scripts/ui-watchdog.py (see "Watchdog" in the header): the output goes to LOG (appended or
# truncated first), the progress goes to stdout, and the call is stopped with status 124 when it stays silent or runs too long.
# The limits are the UI ones for the test run of the UI stage and the stage ones for everything else.
# Usage: run_xcodebuild_watched PHASE LOG append|truncate VERB ARGS...
run_xcodebuild_watched() {
  local phase="$1" log="$2" mode="$3" verb="$4"; shift 4
  local silence="${TAGWERK_STAGE_SILENCE_SECONDS:-900}" max_seconds="${TAGWERK_STAGE_MAX_SECONDS:-0}"
  local options=(--heartbeat "${TAGWERK_HEARTBEAT_SECONDS:-300}") simulator_id=""
  if [[ "$verb" == "test-without-building" && "$CURRENT_STAGE" == "app UI tests" ]]; then
    silence="${TAGWERK_UI_SILENCE_SECONDS:-600}"
    max_seconds="${TAGWERK_UI_MAX_SECONDS:-0}"
    options+=(--query-timeout-streak "${TAGWERK_UI_QUERY_TIMEOUT_STREAK:-3}")
  fi
  # The run budget (see the header) caps the time limit of the call, so the watchdog stops it and writes its diagnostics while the
  # step of the CI job still has time to pack them.
  local budget_left budget_applied=0
  budget_left=$(run_budget_left)
  if [[ -n "$budget_left" ]]; then
    if (( budget_left < MIN_CALL_BUDGET_SECONDS )); then
      echo "RUN BUDGET EXHAUSTED before \"$phase\": $budget_left s of ${TAGWERK_RUN_BUDGET_SECONDS} s are left, the call is not started" >&2
      return 124
    fi
    if (( max_seconds == 0 || budget_left < max_seconds )); then
      max_seconds=$budget_left
      budget_applied=1
    fi
  fi
  [[ "$mode" == "append" ]] && options+=(--append)
  # Only the stages that use the simulator get its diagnostics; a simulator chosen with TAGWERK_TEST_SIMULATOR is never shut down.
  if [[ "$CURRENT_STAGE" == app* && "$DESTINATION" == *id=* ]]; then
    simulator_id="${${DESTINATION#*id=}%%,*}"
    [[ -n "${TAGWERK_TEST_SIMULATOR:-}" ]] || options+=(--shutdown-simulator)
  fi
  local watched_status=0
  /usr/bin/python3 -I "$SCRIPT_DIR/../scripts/ui-watchdog.py" --phase "$phase" --log "$log" --diag-dir "$LOG_DIR" \
    --silence "$silence" --max-seconds "$max_seconds" --simulator-id "$simulator_id" "${options[@]}" \
    -- xcodebuild "$verb" "$@" &
  WATCHDOG_PID=$!
  wait "$WATCHDOG_PID" || watched_status=$?
  WATCHDOG_PID=""
  if (( watched_status == 124 )); then
    echo "STOPPED BY THE WATCHDOG in phase \"$phase\": see the diagnostics folder watchdog-* in $LOG_DIR" >&2
    (( ! budget_applied )) || echo "    its time limit was the rest of the run budget (TAGWERK_RUN_BUDGET_SECONDS=${TAGWERK_RUN_BUDGET_SECONDS})" >&2
  fi
  return $watched_status
}

# Runs xcodebuild <verb> for the tests of a stage, keeps the full log and fails when no test was executed. The verb is
# "test" (build and test in one call, used for the package stages) or "test-without-building" (the test half after
# build_for_testing, which started the log of the stage; this output is appended to it). The log and the result bundle are named
# after the stage, or after RUN_TESTS_LABEL when it is set (the retry of the UI stage has files of its own and starts a new log).
# Usage: run_tests VERB ARGS...
run_tests() {
  local verb="$1"; shift
  local label="${RUN_TESTS_LABEL:-${CURRENT_STAGE// /-}}"
  local log="$LOG_DIR/$label.log"
  # The result bundle name is unique per stage because xcodebuild refuses to overwrite an existing bundle.
  local result_args=()
  if [[ -n "$RESULTS_DIR" ]]; then
    result_args=(-resultBundlePath "$RESULTS_DIR/$label.xcresult")
  fi
  [[ "$verb" == "test-without-building" && -z "${RUN_TESTS_LABEL:-}" ]] || : > "$log"
  local started=$SECONDS watchdog_status=0
  # German is the source language; tests expect German texts and formats (plan english-app, Task 1).
  echo "    $CURRENT_STAGE: xcodebuild $verb started (log: $log)"
  run_xcodebuild_watched "$CURRENT_STAGE: $label $verb" "$log" append "$verb" -testLanguage de -testRegion DE "${result_args[@]}" "$@" || watchdog_status=$?
  if (( watchdog_status != 0 )); then
    FAILED_PHASE="test"
    (( watchdog_status != 124 )) || FAILED_PHASE="hang"
    # Late debugger lookup warnings can otherwise displace every actual XCTest failure from the job log.
    grep -E "error:|✘|failed" "$log" | grep -vF 'IDELaunchParametersSnapshot: debugger version lookup failed' | tail -n 60 >&2 || true
    echo "Full log: $log" >&2
    return 1
  fi
  local elapsed=$((SECONDS - started))
  # Swift Testing prints "Test run with N tests", XCTest prints "Executed N tests". A bundle can print both, one of
  # them with 0 (e.g. UI tests: XCTest only), so the run counts as empty only when no summary reports a test. A scheme
  # with several test bundles prints one summary per bundle: all of them are listed, followed by the total.
  local line count summaries=() total=0
  while IFS= read -r line; do
    count=$(print -r -- "$line" | sed -nE 's/.*Test run with ([0-9]+) tests?.*/\1/p; s/.*Executed ([0-9]+) tests?,.*/\1/p' | head -n 1)
    if [[ -n "$count" && "$count" -gt 0 ]]; then
      line="${line##*] }"
      summaries+=("${line//$'\t'/}")
      total=$((total + count))
    fi
  done < <(grep -E "Test run with [0-9]+ tests?|Executed [0-9]+ tests?," "$log" | grep -v "Test Suite")
  if (( ${#summaries} == 0 )); then
    FAILED_PHASE="test"
    echo "No tests were executed (log: $log)" >&2
    return 1
  fi
  for line in "${summaries[@]}"; do echo "    $line"; done
  if (( ${#summaries} > 1 )); then echo "    $total tests in ${#summaries} test bundles in total"; fi
  echo "    test run took $elapsed s"
}

# Runs xcodebuild build-for-testing and keeps the full log of the stage (it starts the log; run_tests appends the test
# output to it). Both the test runs and TAGWERK_BUILD_ONLY (the CI jobs that refresh the build cache) use this one
# function with the same arguments, so the build products and the DerivedData state are the ones a test run needs.
# Usage: build_for_testing ARGS...
build_for_testing() {
  local log="$LOG_DIR/${CURRENT_STAGE// /-}.log"
  local result_args=()
  if [[ -n "$RESULTS_DIR" ]]; then
    result_args=(-resultBundlePath "$RESULTS_DIR/${CURRENT_STAGE// /-}-build.xcresult")
  fi
  local started=$SECONDS watchdog_status=0
  echo "    $CURRENT_STAGE: xcodebuild build-for-testing started (log: $log)"
  run_xcodebuild_watched "$CURRENT_STAGE: build" "$log" truncate build-for-testing "${result_args[@]}" "$@" || watchdog_status=$?
  # xcodebuild can crash at its start, before it compiles anything, when CoreSimulator reads an inconsistent device set of the
  # host (pull request 380, run 47669841880, UI shard 2: "Invalid parameter not satisfying: devicePair" in
  # -[SimDeviceSet addDevicePairAsync:] on a fresh runner). That is a fault of the host, not of the build, so the build runs once
  # more; the log of the crashed attempt is kept next to the new one.
  if (( watchdog_status != 0 && watchdog_status != 124 )) && grep -q "Terminating app due to uncaught exception" "$log" \
      && grep -q "CoreSimulator" "$log" && ! grep -qE "^(SwiftCompile|CompileSwift|CompileC|SwiftDriver) " "$log"; then
    cp "$log" "${log%.log}-crashed-start.log"
    echo "    xcodebuild crashed in CoreSimulator before building (log: ${log%.log}-crashed-start.log); starting the build once more" >&2
    [[ -z "$RESULTS_DIR" ]] || rm -rf "$RESULTS_DIR/${CURRENT_STAGE// /-}-build.xcresult"
    watchdog_status=0
    run_xcodebuild_watched "$CURRENT_STAGE: build" "$log" truncate build-for-testing "${result_args[@]}" "$@" || watchdog_status=$?
  fi
  # xcodebuild can also start without seeing a single iOS simulator of the host, not even the one this run created a minute
  # earlier (pull request 419, run 48472803458, Fast tests: "Unable to find a device matching the provided destination
  # specifier", only Mac, tvOS, visionOS and watchOS devices listed). It reads the device list once at its start; when simctl
  # does list the requested simulator, the build waits for CoreSimulator to settle and runs once more.
  local requested_simulator="${DESTINATION##*,id=}"
  if (( watchdog_status != 0 && watchdog_status != 124 )) && [[ "$DESTINATION" == *",id="* ]] \
      && grep -q "Unable to find a device matching the provided destination specifier" "$log" \
      && ! grep -qE "^(SwiftCompile|CompileSwift|CompileC|SwiftDriver) " "$log" \
      && xcrun simctl list devices 2> /dev/null | grep -qF "$requested_simulator"; then
    local settle_seconds="${TAGWERK_DEVICE_SETTLE_SECONDS:-30}"
    cp "$log" "${log%.log}-no-device.log"
    echo "    xcodebuild did not see simulator $requested_simulator, which simctl lists (log: ${log%.log}-no-device.log); starting the build once more in $settle_seconds s" >&2
    sleep "$settle_seconds"
    [[ -z "$RESULTS_DIR" ]] || rm -rf "$RESULTS_DIR/${CURRENT_STAGE// /-}-build.xcresult"
    watchdog_status=0
    run_xcodebuild_watched "$CURRENT_STAGE: build" "$log" truncate build-for-testing "${result_args[@]}" "$@" || watchdog_status=$?
  fi
  if (( watchdog_status != 0 )); then
    FAILED_PHASE="build"
    (( watchdog_status != 124 )) || FAILED_PHASE="hang"
    grep -E "error:|✘|failed" "$log" | tail -n 30 >&2 || true
    echo "Full log: $log" >&2
    return 1
  fi
  echo "    build succeeded in $((SECONDS - started)) s (log: $log)"
}

# Takes a stack sample of the app process when a UI test shows that the app does not answer (scripts/ui-hang-sampler.py reads
# the log of the run in the background and writes hang-*.txt into the log folder, which CI uploads). It only watches: it changes no
# test result, and a hang-free run costs one idle process that reads the log once per second.
# Usage: start_ui_hang_sampler LOG, then stop_ui_hang_sampler
start_ui_hang_sampler() {
  local log="$1" simulator_id=""
  [[ "$DESTINATION" == *id=* ]] && simulator_id="${${DESTINATION#*id=}%%,*}"
  UI_HANG_STOP_FILE="$LOG_DIR/.ui-hang-sampler-stop"
  rm -f "$UI_HANG_STOP_FILE"
  /usr/bin/python3 -I "$SCRIPT_DIR/../scripts/ui-hang-sampler.py" "$log" "$LOG_DIR" "$UI_HANG_STOP_FILE" \
    --simulator-id "$simulator_id" >> "$LOG_DIR/ui-hang-sampler.log" 2>&1 &
  UI_HANG_SAMPLER_PID=$!
}

stop_ui_hang_sampler() {
  [[ -n "${UI_HANG_SAMPLER_PID:-}" ]] || return 0
  : > "$UI_HANG_STOP_FILE"
  # The sampler ends after its current sample (3 seconds at most) once it sees the stop file.
  wait "$UI_HANG_SAMPLER_PID" 2> /dev/null || true
  UI_HANG_SAMPLER_PID=""
}

# Written by run_ui_tests when the first attempt never reached the test runner and the whole selection ran once more; read by
# report_retried_ui_tests.
UI_RUNNER_RETRY_MARKER="$LOG_DIR/ui-runner-unreachable"

# True when LOG shows that xcodebuild could not start the test runner and no test started at all. Seen on GitHub runners:
# "Failed to establish communication with the test runner" (pull request 413, run 48268927618) and "Lost connection to
# testmanagerd" before the first test (pull request 417, run 48372462886, UI shard 3).
# Usage: ui_runner_never_started LOG
ui_runner_never_started() {
  local log="$1"
  grep -qE "Failed to establish communication with the test runner|Test runner never began executing tests|Lost connection to testmanagerd" "$log" \
    && ! grep -qE "Test [Cc]ase '[^']+' started" "$log"
}

# Runs the UI tests of the stage and, when some fail, those tests once more alone (see TAGWERK_UI_TEST_RETRIES in the header).
# When the test runner could not be reached and no test started, the whole selection runs once more instead.
# Returns the status of the last attempt: 0 when every test passed, in the first or in the second attempt.
# The retry is a second xcodebuild call, not -retry-tests-on-failure: a failed assertion ends the runner process, and
# xcodebuild then did not repeat the test (the retry list stayed empty in every pull request run of 2026-11-23).
# Usage: run_ui_tests XCODEBUILD_ARGS...
run_ui_tests() {
  local first_log="$LOG_DIR/${CURRENT_STAGE// /-}.log"
  local retry_label="${CURRENT_STAGE// /-}-retry"
  local retry_log="$LOG_DIR/$retry_label.log"
  local attempt_status=0

  rm -f "$retry_log" "$UI_RUNNER_RETRY_MARKER"
  start_ui_hang_sampler "$first_log"
  run_tests test-without-building "$@" "${UI_SELECTION_ARGS[@]}" || attempt_status=$?
  stop_ui_hang_sampler
  if (( attempt_status == 0 )) || ! ui_retries_enabled; then return $attempt_status; fi
  # A run stopped by the watchdog is a hang, not a flaky test: it is reported as it is, without a second attempt.
  if [[ "$FAILED_PHASE" == "hang" ]]; then return $attempt_status; fi
  local budget_left
  budget_left=$(run_budget_left)
  if [[ -n "$budget_left" ]] && (( budget_left < MIN_RETRY_BUDGET_SECONDS )); then
    echo "    the failed UI tests are not retried: $budget_left s of the run budget (${TAGWERK_RUN_BUDGET_SECONDS} s) are left, a retry needs $MIN_RETRY_BUDGET_SECONDS s" >&2
    return $attempt_status
  fi

  local failed_tests=() failed_test retry_args=()
  failed_tests=(${(f)"$(/usr/bin/python3 -I "$SCRIPT_DIR/../scripts/ui-test-log.py" failed "$first_log")"})
  if (( ${#failed_tests} == 0 )) && ui_runner_never_started "$first_log"; then
    # xcodebuild could not reach the test runner, so no test ran (pull request 413, run 48268927618, UI shard 1: "Failed to
    # establish communication with the test runner. (Underlying Error: Channel disconnected)" after a simulator boot of 310 s).
    # That is a fault of the host, not of a test, so the whole selection runs once more.
    echo "    the test runner could not be reached and no test started; running the whole selection once more" >&2
    : > "$UI_RUNNER_RETRY_MARKER"
    attempt_status=0
    : > "$retry_log"
    start_ui_hang_sampler "$retry_log"
    RUN_TESTS_LABEL="$retry_label" run_tests test-without-building "$@" "${UI_SELECTION_ARGS[@]}" || attempt_status=$?
    stop_ui_hang_sampler
    return $attempt_status
  fi
  if (( ${#failed_tests} == 0 )); then
    echo "    no failed test could be read from the log, so nothing is retried (log: $first_log)" >&2
    return $attempt_status
  fi
  if (( ${#failed_tests} > MAX_RETRIED_UI_TESTS )); then
    echo "    ${#failed_tests} UI tests failed (more than $MAX_RETRIED_UI_TESTS): not a flake, nothing is retried" >&2
    return $attempt_status
  fi
  for failed_test in $failed_tests; do
    if [[ ! "$failed_test" =~ '^[A-Za-z0-9_]+/[A-Za-z0-9_]+$' ]]; then
      echo "    unexpected test name \"$failed_test\" in the log, so nothing is retried" >&2
      return $attempt_status
    fi
    retry_args+=("-only-testing:$UI_TEST_TARGET/$failed_test")
  done
  echo "    ${#failed_tests} UI test(s) failed, running them once more: ${failed_tests[*]}"

  attempt_status=0
  : > "$retry_log"
  start_ui_hang_sampler "$retry_log"
  RUN_TESTS_LABEL="$retry_label" run_tests test-without-building "$@" "${retry_args[@]}" || attempt_status=$?
  stop_ui_hang_sampler
  return $attempt_status
}

# Runs the selection of the UI stage TAGWERK_UI_REPEAT times (see the header): one xcodebuild call per repetition, each with its own log
# (iteration-<n>.log) and result bundle, no retry, no stop at the first failure. The loop only ends early when a repetition was
# stopped by the watchdog (a hang: the next repetitions would hang the same way) or when the rest of the run budget is shorter than
# the longest repetition so far (plus 20 percent): the report then names the repetitions that were not run, and the stage is red.
# Returns 0 when every planned repetition ran and passed.
# Usage: run_ui_repetitions XCODEBUILD_ARGS...
run_ui_repetitions() {
  local count="$TAGWERK_UI_REPEAT" offset="${TAGWERK_UI_REPEAT_OFFSET:-0}"
  local index number label started duration longest=0 budget_left needed attempt_status
  local completed=0 failed=0 stop_reason=""
  local report_args=(--first "$((offset + 1))" --expected "$((offset + count))")

  rm -f "$LOG_DIR/ui-repetition-report.txt" "$LOG_DIR"/iteration-*.log(N) "$LOG_DIR"/collect-*.txt(N)
  case "${TAGWERK_UI_COLLECT:-}" in
    collect) report_args+=(--collect) ;;
    collect-all) report_args+=(--collect-all) ;;
  esac
  for index in {1..$count}; do
    number=$((offset + index))
    label="iteration-$number"
    if (( index > 1 )); then
      budget_left=$(run_budget_left)
      needed=$(( longest * 12 / 10 + MIN_CALL_BUDGET_SECONDS ))
      if [[ -n "$budget_left" ]] && (( budget_left < needed )); then
        stop_reason="the run budget (${TAGWERK_RUN_BUDGET_SECONDS} s) has $budget_left s left, the longest repetition so far took $longest s: not run again"
        break
      fi
    fi
    if [[ -n "${TAGWERK_UI_COLLECT:-}" ]]; then
      export TEST_RUNNER_AUDIT_COLLECT_FILE="$LOG_DIR/collect-$number.txt"
      : > "$TEST_RUNNER_AUDIT_COLLECT_FILE"
      if [[ "$TAGWERK_UI_COLLECT" == "collect-all" ]]; then export TEST_RUNNER_AUDIT_COLLECT_ALL=1; fi
    fi
    echo "    repetition $number ($index of $count in this run)"
    started=$SECONDS
    start_ui_hang_sampler "$LOG_DIR/$label.log"
    attempt_status=0
    RUN_TESTS_LABEL="$label" run_tests test-without-building "$@" "${UI_SELECTION_ARGS[@]}" || attempt_status=$?
    stop_ui_hang_sampler
    duration=$(( SECONDS - started ))
    (( duration <= longest )) || longest=$duration
    completed=$((completed + 1))
    if (( attempt_status == 0 )); then
      # A passing repetition needs no result bundle; this keeps a long series small.
      [[ -z "$RESULTS_DIR" ]] || rm -rf "$RESULTS_DIR/$label.xcresult"
    else
      failed=$((failed + 1))
      if [[ "$FAILED_PHASE" == "hang" ]]; then
        stop_reason="repetition $number was stopped by the watchdog (hang): the remaining repetitions are not run"
        break
      fi
    fi
  done

  echo "==> UI repetitions: $completed of $count run in this job, $failed with a failed or aborted test"
  /usr/bin/python3 -I "$SCRIPT_DIR/../scripts/stress-report.py" "$LOG_DIR" "${report_args[@]}" | tee "$LOG_DIR/ui-repetition-report.txt" || true
  if [[ -n "$stop_reason" ]]; then
    echo "INCOMPLETE REPETITION SERIES: $completed of $count repetitions of this job ran; $stop_reason" >&2
    return 1
  fi
  (( failed == 0 ))
}

# Runs a package stage: build and test in one xcodebuild call, only the build with TAGWERK_BUILD_ONLY=1. A package has its
# own build graph, so there is nothing to share and nothing to do between build and test.
run_stage() {
  if [[ -n "${TAGWERK_BUILD_ONLY:-}" ]]; then
    build_for_testing "$@"
  else
    run_tests test "$@"
  fi
}

for package_dir in "$SCRIPT_DIR"/Packages/*(/N); do
  [[ -z "${TAGWERK_ONLY_UI_TESTS:-}" ]] || break
  package_name="${package_dir:t}"
  CURRENT_STAGE="package $package_name"
  echo "==> $CURRENT_STAGE"
  if [[ ! -d "$package_dir/Tests" ]]; then
    echo "    no Tests directory, covered by the app test bundle"
    continue
  fi
  cd "$package_dir"
  package_destination="$DESTINATION"
  case "${PACKAGE_TEST_PLATFORM[$package_name]:-simulator}" in
    macos)
      if ! grep -q '\.macOS(' "$package_dir/Package.swift"; then
        echo "    $package_name is listed for macOS in PACKAGE_TEST_PLATFORM but Package.swift declares no macOS platform" >&2
        stage_failed
      fi
      package_destination="$MACOS_DESTINATION"
      echo "    tests run on macOS (no simulator)"
      ;;
    app-scheme)
      if ! grep -qE "package: *$package_name/${package_name}Tests" "$SCRIPT_DIR/project.yml"; then
        echo "    $package_name is listed for the app scheme in PACKAGE_TEST_PLATFORM but app/project.yml does not run ${package_name}Tests in the scheme Tagwerk" >&2
        stage_failed
      fi
      echo "    tests run in the app scheme (stage app scheme Tagwerk)"
      continue
      ;;
  esac
  scheme=$(resolve_package_scheme "$package_name") || stage_failed
  package_derived_data=$(default_derived_data_folder "$package_dir")
  [[ -z "$package_derived_data" ]] || remove_embedded_resource_bundles "$package_derived_data/Build/Products"
  run_stage -scheme "$scheme" -destination "$package_destination" || stage_failed
done

CURRENT_STAGE="app (xcodegen)"
echo "==> $CURRENT_STAGE"
cd "$SCRIPT_DIR"
xcodegen --quiet || stage_failed

CURRENT_STAGE="app scheme Tagwerk"
echo "==> $CURRENT_STAGE"
if [[ -n "${TAGWERK_ONLY_UI_TESTS:-}" ]]; then
  echo "    skipped (TAGWERK_ONLY_UI_TESTS)"
else
  # The scheme also runs the tests of the packages that need the simulator (AIKit). One build, then the tests.
  APP_ARGS=(-project "$SCRIPT_DIR/Tagwerk.xcodeproj" -scheme Tagwerk -destination "$DESTINATION" -derivedDataPath "$DERIVED")
  remove_embedded_resource_bundles "$DERIVED/Build/Products" "*-iphonesimulator"
  build_for_testing "${APP_ARGS[@]}" || stage_failed
  verify_embedded_resource_bundles "$DERIVED/Build/Products" || { FAILED_PHASE="build"; stage_failed; }
  if [[ -z "${TAGWERK_BUILD_ONLY:-}" ]]; then
    run_tests test-without-building "${APP_ARGS[@]}" || stage_failed
  fi
fi

if [[ -n "${TAGWERK_SAMPLE_LABEL:-}" && -n "${TAGWERK_ONLY_UI_TESTS:-}" ]]; then
  echo "    measuring app queries for the $TAGWERK_SAMPLE_LABEL sample"
  SAMPLE_ARGS=(-project "$SCRIPT_DIR/Tagwerk.xcodeproj" -scheme Tagwerk -destination "$DESTINATION" -derivedDataPath "$DERIVED")
  remove_embedded_resource_bundles "$DERIVED/Build/Products" "*-iphonesimulator"
  build_for_testing "${SAMPLE_ARGS[@]}" || stage_failed
  verify_embedded_resource_bundles "$DERIVED/Build/Products" || { FAILED_PHASE="build"; stage_failed; }
  run_tests test-without-building "${SAMPLE_ARGS[@]}" -only-testing:TagwerkTests/PerformanceAuditBenchmarks || stage_failed
  grep -Eo 'TWPERF [^[:cntrl:]]*' "$LOG_DIR/app-scheme-Tagwerk.log" || true
fi

CURRENT_STAGE="app UI tests"
echo "==> $CURRENT_STAGE"
if [[ -n "${TAGWERK_SKIP_UI_TESTS:-}" ]]; then
  echo "    skipped (TAGWERK_SKIP_UI_TESTS)"
else
  # Same scheme, destination and derived data folder for the build and the test run. The build comes first and without
  # the UI stage lock: waiting for another UI stage does not delay it, and the lock only covers the test run. With
  # TAGWERK_BUILD_ONLY nothing else happens (no simulator boot, permissions or test selection: nothing is executed).
  UI_ARGS=(-project "$SCRIPT_DIR/Tagwerk.xcodeproj" -scheme TagwerkUITests -destination "$DESTINATION" -derivedDataPath "$DERIVED")
  # An invalid selection is reported before the build, not after it.
  if [[ -z "${TAGWERK_BUILD_ONLY:-}" ]]; then build_ui_selection_args || stage_failed; fi
  remove_embedded_resource_bundles "$DERIVED/Build/Products" "*-iphonesimulator"
  build_for_testing "${UI_ARGS[@]}" || stage_failed
  verify_embedded_resource_bundles "$DERIVED/Build/Products" || { FAILED_PHASE="build"; stage_failed; }
  if [[ -z "${TAGWERK_BUILD_ONLY:-}" ]]; then
    # Only one UI test stage runs on the machine at a time (waits up to 60 minutes, then exits with code 2).
    echo "    taking the UI stage lock"
    tagwerk_acquire_ui_lock || exit 2
    # The UI tests read the demo data from the Calendar and Reminders stores; the permissions are granted
    # beforehand, so no system dialog can interrupt a test. The simulator is booted for this (the end of the run shuts it down).
    echo "    preparing the simulator for the UI tests"
    tagwerk_prepare_ui_simulator "$DESTINATION" "$SCRIPT_DIR/Tagwerk.xcodeproj" || stage_failed
    echo "    running the UI tests"
    ui_status=0
    if [[ -n "${TAGWERK_UI_REPEAT:-}" ]]; then
      run_ui_repetitions "${UI_ARGS[@]}" || ui_status=$?
    else
      run_ui_tests "${UI_ARGS[@]}" || ui_status=$?
    fi
    # The list is reported even when the stage fails: a test that wobbles is worth knowing about.
    if [[ -z "${TAGWERK_UI_REPEAT:-}" ]] && ui_retries_enabled; then
      retry_logs=("$LOG_DIR/app-UI-tests.log")
      [[ ! -s "$LOG_DIR/app-UI-tests-retry.log" ]] || retry_logs+=("$LOG_DIR/app-UI-tests-retry.log")
      report_retried_ui_tests "$LOG_DIR/retried-ui-tests.md" "${retry_logs[@]}"
    fi
    tagwerk_release_ui_lock
    (( ui_status == 0 )) || stage_failed
  fi
fi

# The watch app and its complications build for the watch simulator, which needs the SDK only, not a runtime. They are not part
# of the project that the stages above built (app/project-watch.yml joins it only with TAGWERK_WATCH=1, so the device install of
# the phone alone keeps signing); this stage generates the project once more with them, after the stages that must not
# build the watch app along. Their rules (snapshot, next-up choice, queue, texts) live in TagwerkCore and are tested in the
# package stage. The string catalog check below reads the .stringsdata of this build.
CURRENT_STAGE="watch build"
echo "==> $CURRENT_STAGE"
if [[ -n "${TAGWERK_ONLY_UI_TESTS:-}" ]]; then
  echo "    skipped (TAGWERK_ONLY_UI_TESTS)"
else
  ( cd "$SCRIPT_DIR" && TAGWERK_WATCH=1 xcodegen --quiet ) || stage_failed
  remove_embedded_resource_bundles "$DERIVED/Build/Products" "*-watchsimulator"
  # In Xcode 27.2 the widget's preview and debug dylib linkers write the same per-architecture
  # dependency_info.dat in parallel (run 51648154919). Link the executable directly for this build.
  run_xcodebuild_watched "$CURRENT_STAGE: build" "$LOG_DIR/watch-build.log" truncate build \
      -project "$SCRIPT_DIR/Tagwerk.xcodeproj" -scheme TagwerkWatch -destination 'generic/platform=watchOS Simulator' \
      -derivedDataPath "$DERIVED" ENABLE_DEBUG_DYLIB=NO || {
    FAILED_PHASE="build"
    grep -E "error:" "$LOG_DIR/watch-build.log" | sort -u | tail -n 30 >&2 || true
    echo "Full log: $LOG_DIR/watch-build.log" >&2
    stage_failed
  }
  verify_embedded_resource_bundles "$DERIVED/Build/Products" || { FAILED_PHASE="build"; stage_failed; }
  echo "    TagwerkWatch and TagwerkWatchWidget build for watchOS Simulator"
  # There is no watch test target: the rules are tested in TagwerkCore, and nothing runs on a watch here (no runtime, no watch).
  echo "    no on-watch tests: the rules run in the TagwerkCore tests, the phone side in TagwerkTests/WatchBridgeTests"
fi

CURRENT_STAGE="string catalogs"
echo "==> $CURRENT_STAGE"
if [[ -n "${TAGWERK_ONLY_UI_TESTS:-}" ]]; then
  echo "    skipped (TAGWERK_ONLY_UI_TESTS)"
elif [[ -n "${TAGWERK_BUILD_ONLY:-}" ]]; then
  echo "    skipped (TAGWERK_BUILD_ONLY)"
else
  /usr/bin/python3 "$SCRIPT_DIR/../scripts/check-strings.py" --require-english || stage_failed
  # Text colours: the named tones of Common/TextTones.swift instead of the system grey and system colours (strand K).
  /usr/bin/python3 "$SCRIPT_DIR/../scripts/check-colors.py" || stage_failed
  "$SCRIPT_DIR/../scripts/sync-strings.sh" --check --no-build --derived-data "$DERIVED" || stage_failed
  echo "    catalogs match the source code"
fi

# Temporary measurement branch: retain only the synthetic metric lines of passing tests.
for metric_log in "$LOG_DIR"/app-scheme-Tagwerk.log(N) "$LOG_DIR"/iteration-*.log(N) "$LOG_DIR"/app-UI-tests.log(N); do
  [[ -n "${TAGWERK_SAMPLE_LABEL:-}" && "$metric_log" == */app-scheme-Tagwerk.log ]] && continue
  grep -Eo 'TWPERF [^[:cntrl:]]*' "$metric_log" || true
done
CURRENT_STAGE="done"
if [[ -n "${TAGWERK_BUILD_ONLY:-}" ]]; then
  echo "ALL BUILDS SUCCEEDED (build only, no tests were run)"
else
  echo "ALL TESTS PASSED"
fi
