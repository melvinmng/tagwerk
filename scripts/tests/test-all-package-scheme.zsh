#!/bin/zsh
# Tests for resolve_package_scheme in app/test-all.sh (run: zsh scripts/tests/test-all-package-scheme.zsh).
# xcodebuild is replaced by a shell function; no build or simulator is started.
set -u
ROOT="${0:A:h:h:h}"

failures=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1"$'\n'"     expected: $2"$'\n'"     actual:   $3"; failures=$((failures + 1)); fi
}

# Runs resolve_package_scheme with the given xcodebuild stub body; prints "<stdout>|rc=<code>|<first line of stderr>".
run_resolve() {
  (
    export TAGWERK_SOURCE_ONLY=1
    source "$ROOT/app/test-all.sh"
    eval "xcodebuild() { $1 }"
    local errors_file=$(mktemp) output rc=0
    output=$(resolve_package_scheme Kit 2> "$errors_file") || rc=$?
    print -r -- "$output|rc=$rc|$(head -n 1 "$errors_file")"
    rm -f "$errors_file"
  )
}

check "the plain scheme is used when it exists" "Kit|rc=0|" \
  "$(run_resolve 'print -r -- "{\"workspace\":{\"schemes\":[\"Kit\",\"Other\"]}}"')"
check "the package scheme is used otherwise" "Kit-Package|rc=0|" \
  "$(run_resolve 'print -r -- "{\"workspace\":{\"schemes\":[\"Kit-Package\"]}}"')"
check "a failing xcodebuild stops with a clear message" "|rc=1|xcodebuild -list -json failed in $PWD while resolving the scheme of package Kit:" \
  "$(run_resolve 'echo "no workspace" >&2; return 66')"
check "invalid JSON stops with a clear message" "|rc=1|xcodebuild -list -json returned no usable scheme list for package Kit (JSONDecodeError: Expecting value: line 1 column 1 (char 0))" \
  "$(run_resolve 'print -r -- "not json"')"
check "JSON without a workspace stops with a clear message" "|rc=1|xcodebuild -list -json returned no usable scheme list for package Kit (KeyError: 'workspace')" \
  "$(run_resolve 'print -r -- "{\"project\":{}}"')"

# Exercise the CI retry policy without a network connection or real delays.
retry_case() (
  export TAGWERK_SOURCE_ONLY=1 GITHUB_ACTIONS="${3:-true}"
  source "$ROOT/app/test-all.sh"
  local diagnostic="$1" failures_left="$2" work output rc=0
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  sleep() { print "$1" >> "$work/delays" }
  xcodebuild() {
    print call >> "$work/calls"
    if (( $(grep -c call "$work/calls") <= failures_left )); then
      print -r -- "xcodebuild: error: Could not resolve package dependencies:" >&2
      print -r -- "$diagnostic" >&2
      return 74
    fi
    print -r -- '{"workspace":{"schemes":["Kit"]}}'
  }
  : > "$work/delays"
  output=$(resolve_package_scheme Kit 2> "$work/errors") || rc=$?
  print -r -- "$output|$rc|$(grep -c call "$work/calls")|$(paste -sd, "$work/delays")"
)

missing_cache="fatal: cannot change to '/Users/runner/Library/Caches/org.swift.swiftpm/repositories/swift-markdown-123': No such file or directory"
check "a missing SwiftPM checkout recovers in the same job" "Kit|0|2|5" "$(retry_case "$missing_cache" 1)"
check "DNS failures back off before recovery" "Kit|0|3|5,15" "$(retry_case 'Could not resolve host: github.com' 2)"
check "persistent network failures remain red" "|1|3|5,15" "$(retry_case 'Connection timed out' 4)"
check "missing local paths fail immediately" "|1|1|" "$(retry_case "fatal: cannot change to '/tmp/project': No such file or directory" 1)"
check "conflicting versions fail immediately" "|1|1|" "$(retry_case 'incompatible versions' 1)"
check "local runs fail immediately" "|1|1|" "$(retry_case "$missing_cache" 1 false)"

if (( failures > 0 )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
