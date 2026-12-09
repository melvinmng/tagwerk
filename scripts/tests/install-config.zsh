#!/bin/zsh
# Tests for scripts/install-config.zsh, the local configuration of the device installers (run: zsh scripts/tests/install-config.zsh).
# Focus: the Apple Watch switch. The watch targets join the project only with WATCH_ENABLED=1; without it (the default) an
# inherited TAGWERK_WATCH must not leak in, because the device build would then sign the watch App IDs that Xcode never confirmed.
set -u
ROOT="${0:A:h:h:h}"
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

failures=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1"$'\n'"     expected: $2"$'\n'"     actual:   $3"; failures=$((failures + 1)); fi
}

BASE_CONFIG=$'DEVICE_ID=00008101-001A2B3C4D5E\nDEVELOPMENT_TEAM=ABCDE12345\nTAGWERK_BUNDLE_ID=org.example.tagwerk\n'

# load_config <extra config lines> [inherited TAGWERK_WATCH]: sources the file in a subshell and prints "rc=<status> watch=<TAGWERK_WATCH or -> device=<WATCH_DEVICE_ID or ->".
load_config() {
  local extra="$1" inherited="${2:-}"
  local home="$WORK_DIR/home"
  rm -rf "$home"
  mkdir -p "$home/Library/Application Support/Tagwerk"
  print -rn -- "$BASE_CONFIG$extra" > "$home/Library/Application Support/Tagwerk/config"
  (
    export HOME="$home"
    if [[ -n "$inherited" ]]; then export TAGWERK_WATCH="$inherited"; else unset TAGWERK_WATCH; fi
    source "$ROOT/scripts/install-config.zsh" > /dev/null 2>&1
    rc=$?
    print "rc=$rc watch=${TAGWERK_WATCH:--} device=${WATCH_DEVICE_ID:--}"
  )
}

check "no watch keys: the watch stays off"            "rc=0 watch=- device=-"     "$(load_config '')"
check "an inherited TAGWERK_WATCH does not leak in"   "rc=0 watch=- device=-"     "$(load_config '' 1)"
check "WATCH_ENABLED=0 keeps the watch off"           "rc=0 watch=- device=-"     "$(load_config $'WATCH_ENABLED=0\n' 1)"
check "WATCH_ENABLED=1 turns it on for xcodegen"      "rc=0 watch=1 device=-"     "$(load_config $'WATCH_ENABLED=1\n')"
check "WATCH_DEVICE_ID is read"                       "rc=0 watch=1 device=0000-AB" "$(load_config $'WATCH_ENABLED=1\nWATCH_DEVICE_ID=0000-AB\n')"
check "WATCH_ENABLED must be 0 or 1"                  "rc=64 watch=- device=-"    "$(load_config $'WATCH_ENABLED=yes\n')"
check "WATCH_DEVICE_ID must look like an identifier"  "rc=64 watch=- device=a b" "$(load_config $'WATCH_DEVICE_ID=a b\n')"
check "an unknown key is still refused"               "rc=64 watch=- device=-"    "$(load_config $'WATCH_ENABLE=1\n')"

if (( failures > 0 )); then print "$failures check(s) failed"; exit 1; fi
print "all checks passed"
