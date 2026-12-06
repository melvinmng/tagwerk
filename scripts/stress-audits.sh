#!/bin/zsh
# Repeats the accessibility audit UI tests and reports which tests or findings are not stable.
#
# Every iteration is a run of its own (own log, own collect file), without retry on failure and without stopping
# at the first failure, so each repetition counts. Run it when audits, UITestMode, DemoData or the app start change;
# it takes many times as long as app/test-all.sh. One test run per checkout: the script takes the same lock as
# app/test-all.sh. It also takes a slot of the simulator pool and, for the repetitions, the machine-wide UI stage lock
# (see scripts/test-env.sh); the simulator is shut down at the end unless TAGWERK_KEEP_SIMULATOR=1.
#
# Long series do not belong on this machine: scripts/ci-remote-test.py runs the same repetitions on GitHub Actions, spread over up to four
# macOS jobs, with the same report (scripts/stress-report.py). This script stays for short series and for a GitHub outage.
#
# Usage: scripts/stress-audits.sh [--collect | --collect-all] [iterations] [only-testing ...]
#   iterations     number of repetitions (default 10)
#   only-testing   test selectors relative to the UI test bundle, e.g. AccessibilityAuditRecipesUITests/testAuditCreateRecipe;
#                  default: all audit classes
#   --collect      collect mode (TEST_RUNNER_AUDIT_COLLECT_FILE): the audits do not fail, every finding that is not on the
#                  allowlist is written to a file per iteration; the report lists each finding with the number of iterations it
#                  appeared in. Findings that do not appear in every iteration are the flaky ones. With the default test
#                  selection the report also lists the allowlist entries that no finding matched in any iteration (dead entries).
#   --collect-all  collect mode that writes every finding, the accepted ones with the allowlist entry and pattern that cover them
#                  (TEST_RUNNER_AUDIT_COLLECT_ALL=1). The report adds a table per allowlist entry (findings per screen, default size
#                  and AX5/dark apart) and, with the default test selection, the patterns of the entries that covered no finding.
# Exit codes: 0 all repetitions passed (collect mode: always), 1 at least one failure, 2 setup failure or another run is active

set -euo pipefail

export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"

REPO_ROOT="${0:A:h:h}"
APP_DIR="$REPO_ROOT/app"
source "$REPO_ROOT/scripts/test-env.sh"

COLLECT=0
COLLECT_ALL=0
if [[ "${1:-}" == "--collect" ]]; then COLLECT=1; shift; fi
if [[ "${1:-}" == "--collect-all" ]]; then COLLECT=1; COLLECT_ALL=1; shift; fi
ITERATIONS="${1:-10}"
(( $# > 0 )) && shift
if ! [[ "$ITERATIONS" =~ '^[1-9][0-9]*$' ]]; then
  echo "Usage: scripts/stress-audits.sh [--collect | --collect-all] [iterations] [only-testing ...]" >&2
  exit 2
fi
SELECTORS=("$@")
ALL_CLASSES=0
if (( ${#SELECTORS} == 0 )); then
  SELECTORS=(AccessibilityAuditUITests AccessibilityAuditLargeTextUITests AccessibilityAuditRecipesUITests AccessibilityAuditRecipesLargeTextUITests
             AccessibilityAuditEveningUITests AccessibilityAuditEveningLargeTextUITests)
  ALL_CLASSES=1
fi

tagwerk_acquire_run_lock || exit 2
# Gives back the locks and the pool simulator at the end, also after Ctrl-C or a termination signal.
trap tagwerk_cleanup_run EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

DESTINATION=$(tagwerk_test_destination) || exit 2
RUN_DIR="$TAGWERK_TEST_LOG_DIR/stress-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN_DIR"
echo "==> stress run: $ITERATIONS iteration(s), $DESTINATION, logs in $RUN_DIR"

echo "==> xcodegen"
(cd "$APP_DIR" && xcodegen --quiet) || exit 2

echo "==> build-for-testing"
if ! xcodebuild build-for-testing -project "$APP_DIR/Tagwerk.xcodeproj" -scheme TagwerkUITests -destination "$DESTINATION" \
    -derivedDataPath "$TAGWERK_TEST_DERIVED" -testLanguage de -testRegion DE > "$RUN_DIR/build.log" 2>&1; then
  grep -E "error:" "$RUN_DIR/build.log" | tail -n 20 >&2 || true
  echo "Build failed (log: $RUN_DIR/build.log)" >&2
  exit 2
fi

# The build is done before the UI stage lock is taken, so waiting for another UI stage does not delay the build and the
# lock is only held while tests run.
tagwerk_acquire_ui_lock || exit 2
tagwerk_prepare_ui_simulator "$DESTINATION" "$APP_DIR/Tagwerk.xcodeproj" || exit 2

ONLY_ARGUMENTS=()
for selector in "${SELECTORS[@]}"; do ONLY_ARGUMENTS+=("-only-testing:TagwerkUITests/$selector"); done

for iteration in {1..$ITERATIONS}; do
  log="$RUN_DIR/iteration-$iteration.log"
  started=$SECONDS
  if (( COLLECT )); then
    export TEST_RUNNER_AUDIT_COLLECT_FILE="$RUN_DIR/collect-$iteration.txt"
    : > "$TEST_RUNNER_AUDIT_COLLECT_FILE"
    if (( COLLECT_ALL )); then export TEST_RUNNER_AUDIT_COLLECT_ALL=1; fi
  fi
  # A failing run is expected data here: the exit code is not evaluated, the log is.
  xcodebuild test-without-building -project "$APP_DIR/Tagwerk.xcodeproj" -scheme TagwerkUITests -destination "$DESTINATION" \
    -derivedDataPath "$TAGWERK_TEST_DERIVED" -testLanguage de -testRegion DE "${ONLY_ARGUMENTS[@]}" > "$log" 2>&1 || true
  echo "    iteration $iteration/$ITERATIONS: $((SECONDS - started)) s, $(grep -Ec "^Test [Cc]ase '.*' failed" "$log" || true) failed test(s)"
done

echo "==> report"
REPORT_ARGUMENTS=()
(( COLLECT )) && REPORT_ARGUMENTS+=(--collect)
(( COLLECT_ALL )) && REPORT_ARGUMENTS+=(--collect-all)
(( ALL_CLASSES )) && REPORT_ARGUMENTS+=(--all-classes)
# The report lives in scripts/stress-report.py, which the repetition runs of app/test-all.sh and CI use as well.
report_status=0
/usr/bin/python3 -I "$REPO_ROOT/scripts/stress-report.py" "$RUN_DIR" "${REPORT_ARGUMENTS[@]}" || report_status=$?
exit $report_status
