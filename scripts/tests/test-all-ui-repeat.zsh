#!/bin/zsh
# Tests for the repetition series of app/test-all.sh (TAGWERK_UI_REPEAT; run: zsh scripts/tests/test-all-ui-repeat.zsh).
# xcodebuild, xcodegen and xcrun are replaced by stubs: every UI test call runs the tests named by -only-testing (one test case per
# selected entry) and reports them as passed, except in the calls named in STUB_FAIL_CALLS (numbers of the test calls, counted from 1),
# where the first selected test fails, and STUB_LOST_CALLS, where it is lost without a result line. No build, simulator or test runs.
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
cat > "$STUB_BIN/xcodebuild" <<'STUB'
#!/bin/zsh
print -r -- "$* [collect=${TEST_RUNNER_AUDIT_COLLECT_FILE:-} all=${TEST_RUNNER_AUDIT_COLLECT_ALL:-}]" >> "$STUB_XCODEBUILD_CALLS"
case "$*" in
  *-list*) print '{"workspace": {"schemes": []}}' ;;
  *-showBuildSettings*) print '    PRODUCT_BUNDLE_IDENTIFIER = de.tagwerk.stub' ;;
  test-without-building*-scheme\ TagwerkUITests*)
    call=$(( $(grep -c '^test-without-building ' "$STUB_XCODEBUILD_CALLS") ))
    sleep "${STUB_CALL_SECONDS:-0}"
    if [[ "$*" =~ '-resultBundlePath ([^ ]+)' ]]; then mkdir -p "${match[1]}"; fi
    entries=(${(M)${=*}:#-only-testing:*})
    tests=()
    failed=0
    lost=0
    for entry in $entries; do tests+=("${entry#-only-testing:TagwerkUITests/}"); done
    for name in $tests; do
      print "Test Case '-[TagwerkUITests.${name%%/*} ${name##*/}]' started."
      if [[ " ${STUB_FAIL_CALLS:-} " == *" $call "* && $name == ${tests[1]} ]]; then
        print "/x/${name%%/*}.swift:1: error: -[TagwerkUITests.${name%%/*} ${name##*/}] : XCTAssertTrue failed"
        print "Test Case '-[TagwerkUITests.${name%%/*} ${name##*/}]' failed (1.0 seconds)."; failed=$((failed + 1))
      elif [[ " ${STUB_LOST_CALLS:-} " == *" $call "* && $name == ${tests[1]} ]]; then
        print "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches."; lost=1
      else
        print "Test Case '-[TagwerkUITests.${name%%/*} ${name##*/}]' passed (1.0 seconds)."
      fi
    done
    print "Executed ${#tests} tests, with $failed failures (0 unexpected) in 1.0 (1.0) seconds"
    (( failed + lost == 0 )) || exit 65 ;;
  *) ;;
esac
STUB
cat > "$STUB_BIN/xcodegen" <<'STUB'
#!/bin/zsh
STUB
cat > "$STUB_BIN/xcrun" <<'STUB'
#!/bin/zsh
STUB
chmod +x "$STUB_BIN"/*

SIMULATOR_ID="00000000-0000-0000-0000-000000000000"

# Runs the UI stage with the stubs and the given environment assignments; prints "rc=<exit code>". The output of the script is in
# $WORK_DIR/output.txt, the xcodebuild calls in $WORK_DIR/calls.txt and the logs in $WORK_DIR/logs.
run_ui_stage() {
  local assignment
  : > "$WORK_DIR/calls.txt"
  rm -rf "$WORK_DIR/logs" "$WORK_DIR/results"
  (
    unset TAGWERK_SKIP_UI_TESTS TAGWERK_UI_ONLY TAGWERK_UI_TEST_SET TAGWERK_UI_TEST_RETRIES TAGWERK_BUILD_ONLY TAGWERK_UI_REPEAT TAGWERK_UI_REPEAT_OFFSET \
      TAGWERK_UI_COLLECT STUB_FAIL_CALLS STUB_LOST_CALLS STUB_CALL_SECONDS TAGWERK_RUN_BUDGET_SECONDS TAGWERK_MIN_CALL_BUDGET_SECONDS TAGWERK_UI_SHARD
    export PATH="$STUB_BIN:$PATH" STUB_XCODEBUILD_CALLS="$WORK_DIR/calls.txt" TAGWERK_ONLY_UI_TESTS=1
    export TAGWERK_TEST_SIMULATOR="$SIMULATOR_ID" TAGWERK_TEST_DERIVED_DATA="$WORK_DIR/derived" TAGWERK_TEST_LOG_DIR="$WORK_DIR/logs"
    export TAGWERK_TEST_RESULTS_DIR="$WORK_DIR/results" TAGWERK_LOCK_DIR="$WORK_DIR/locks"
    for assignment in "$@"; do export "$assignment"; done
    "$ROOT/app/test-all.sh" > "$WORK_DIR/output.txt" 2>&1
  )
  print "rc=$?"
}
test_calls() { grep -c '^test-without-building ' "$WORK_DIR/calls.txt"; }
logs() { (cd "$WORK_DIR/logs" 2> /dev/null && print -r -- iteration-*.log(N) | tr ' ' '\n' | sort -t- -k2 -n | tr '\n' ' '); }

# Three repetitions that pass: green, three test calls, one log per repetition, the report, no retry.
check "three passing repetitions: green" "rc=0" "$(run_ui_stage 'TAGWERK_UI_ONLY=AUITests BUITests/testB' TAGWERK_UI_REPEAT=3)"
check "three passing repetitions: three test calls" "3" "$(test_calls)"
check "three passing repetitions: a log per repetition" "iteration-1.log iteration-2.log iteration-3.log " "$(logs)"
check "three passing repetitions: the report counts every run" "1" "$(grep -c 'Iterations: 3 of 3 expected' "$WORK_DIR/logs/ui-repetition-report.txt")"
check "three passing repetitions: the report is also printed" "1" "$(grep -c 'Iterations: 3 of 3 expected' "$WORK_DIR/output.txt")"
check "three passing repetitions: the selection is passed to every call" "3" "$(grep '^test-without-building ' "$WORK_DIR/calls.txt" | grep -c -- '-only-testing:TagwerkUITests/AUITests .*-only-testing:TagwerkUITests/BUITests/testB')"
check "three passing repetitions: no result bundle is kept for a passing run" "0" "$(ls "$WORK_DIR/results" 2> /dev/null | grep -c '^iteration-')"

# A failing repetition: red, all repetitions run, no retry call, the report names the test.
check "a failing repetition: red" "rc=1" "$(run_ui_stage 'TAGWERK_UI_ONLY=AUITests BUITests/testB' TAGWERK_UI_REPEAT=3 'STUB_FAIL_CALLS=2')"
check "a failing repetition: all three repetitions ran, nothing was retried" "3" "$(test_calls)"
check "a failing repetition: the report shows one failed run of three" "1" "$(grep -cE '^AUITests/AUITests +3 +1 +0' "$WORK_DIR/logs/ui-repetition-report.txt")"
check "a failing repetition: the result bundle of the failed run is kept" "iteration-2.xcresult" "$(ls "$WORK_DIR/results" 2> /dev/null | grep '^iteration-')"
check "a failing repetition: the stage is reported as failed" "1" "$(grep -c '^TESTS FAILED in stage: app UI tests$' "$WORK_DIR/output.txt")"
check "a failing repetition: retries are on by default and still do not apply" "0" "$(grep -c 'RETRIED UI TESTS' "$WORK_DIR/output.txt")"

# A test lost with the runner counts as aborted.
check "a lost test: red" "rc=1" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=2 'STUB_LOST_CALLS=1')"
check "a lost test: the report shows it as aborted" "1" "$(grep -cE '^AUITests/AUITests +2 +0 +1' "$WORK_DIR/logs/ui-repetition-report.txt")"

# The numbers of a job of a split series continue after the other jobs, and the report expects exactly these.
check "an offset: green" "rc=0" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=2 TAGWERK_UI_REPEAT_OFFSET=4)"
check "an offset: the logs are numbered 5 and 6" "iteration-5.log iteration-6.log " "$(logs)"
check "an offset: the report expects 5 to 6" "1" "$(grep -c 'Iterations: 2 of 2 expected' "$WORK_DIR/logs/ui-repetition-report.txt")"

# Collect mode: every repetition gets its own collect file in the environment of the test call.
check "collect-all: green" "rc=0" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=2 TAGWERK_UI_COLLECT=collect-all)"
check "collect-all: a collect file per repetition in the call environment" "2" "$(grep '^test-without-building ' "$WORK_DIR/calls.txt" | grep -c "collect=$WORK_DIR/logs/collect-[12].txt all=1")"
check "collect-all: the report lists the collected findings" "1" "$(grep -c 'Collected findings that are not on the allowlist' "$WORK_DIR/logs/ui-repetition-report.txt")"
run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=1 TAGWERK_UI_COLLECT=collect > /dev/null
check "collect: the flag of the all mode is not set" "1" "$(grep '^test-without-building ' "$WORK_DIR/calls.txt" | grep -c "collect=$WORK_DIR/logs/collect-1.txt all=\]")"

# The run budget: the loop does not start a repetition that no longer fits and says so.
check "a budget that fits one repetition only: red" "rc=1" \
  "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=4 TAGWERK_RUN_BUDGET_SECONDS=8 TAGWERK_MIN_CALL_BUDGET_SECONDS=1 STUB_CALL_SECONDS=3)"
check "a budget that fits one repetition only: fewer repetitions than planned ran" "1" "$([[ $(test_calls) -lt 4 && $(test_calls) -ge 1 ]] && print 1 || print 0)"
check "a budget that fits one repetition only: the incomplete series is named" "1" "$(grep -c '^INCOMPLETE REPETITION SERIES: .* of 4 repetitions of this job ran' "$WORK_DIR/output.txt")"
check "a budget that fits one repetition only: the report lists the missing ones" "1" "$(grep -c '^MISSING iterations' "$WORK_DIR/logs/ui-repetition-report.txt")"

# Invalid combinations are rejected before the build.
check "repetitions without a selection: rejected" "rc=1" "$(run_ui_stage TAGWERK_UI_REPEAT=2)"
check "repetitions without a selection: the reason is named" "1" "$(grep -c 'TAGWERK_UI_REPEAT needs TAGWERK_UI_ONLY' "$WORK_DIR/output.txt")"
check "an invalid repetition count: rejected" "rc=1" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=0x)"
check "collect mode without repetitions: rejected" "rc=1" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_COLLECT=collect)"
check "an invalid collect mode: rejected" "rc=1" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=1 TAGWERK_UI_COLLECT=all)"
check "an invalid offset: rejected" "rc=1" "$(run_ui_stage TAGWERK_UI_ONLY=AUITests TAGWERK_UI_REPEAT=1 TAGWERK_UI_REPEAT_OFFSET=-1)"
check "nothing was built or tested for an invalid combination" "0" "$(test_calls)"

if (( failures > 0 )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
