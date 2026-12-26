# Loads the local configuration shared by both device installers.
CONFIG_FILE="$HOME/Library/Application Support/Tagwerk/config"
if [[ ! -f "$CONFIG_FILE" ]]; then
  echo "Missing $CONFIG_FILE. Follow the iPhone setup in the repository README." >&2
  return 64
fi

DEVICE_ID=""
DEVELOPMENT_TEAM=""
TAGWERK_BUNDLE_ID=""
GITHUB_CLIENT_ID=""
JIRA_OAUTH_ORIGIN=""
WATCH_ENABLED=""
WATCH_DEVICE_ID=""

while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  [[ -z "$line" || "$line" == \#* ]] && continue
  if [[ "$line" != *=* ]]; then
    echo "Invalid configuration line in $CONFIG_FILE." >&2
    return 64
  fi
  key="${line%%=*}"
  val="${line#*=}"
  key="${key%"${key##*[![:space:]]}"}"
  val="${val#"${val%%[![:space:]]*}"}"
  if [[ ( "$val" == \'*\' || "$val" == \"*\" ) && ${#val} -ge 2 ]]; then
    if [[ "$val" == \'*\' ]]; then
      val="${val:1:-1}"
    else
      val="${val:1:-1}"
      if [[ "$val" == *[\$\`]* ]]; then
        echo "Unsupported substitution in $CONFIG_FILE for $key." >&2
        return 64
      fi
    fi
  elif [[ "$val" == *[\$\`\;\|\&\<\>\(\)]* ]]; then
    echo "Unsupported syntax in $CONFIG_FILE for $key." >&2
    return 64
  fi
  case "$key" in
    DEVICE_ID) DEVICE_ID="$val" ;;
    DEVELOPMENT_TEAM) DEVELOPMENT_TEAM="$val" ;;
    TAGWERK_BUNDLE_ID) TAGWERK_BUNDLE_ID="$val" ;;
    GITHUB_CLIENT_ID) GITHUB_CLIENT_ID="$val" ;;
    JIRA_OAUTH_ORIGIN) JIRA_OAUTH_ORIGIN="$val" ;;
    WATCH_ENABLED) WATCH_ENABLED="$val" ;;
    WATCH_DEVICE_ID) WATCH_DEVICE_ID="$val" ;;
    *)
      echo "Unknown configuration key '$key' in $CONFIG_FILE." >&2
      return 64
      ;;
  esac
done < "$CONFIG_FILE"

if [[ ! "${DEVICE_ID:-}" =~ '^[A-Za-z0-9-]+$' ]] || [[ ! "${DEVELOPMENT_TEAM:-}" =~ '^[A-Z0-9]{10}$' ]]; then
  echo "Set DEVICE_ID and a 10-character DEVELOPMENT_TEAM in $CONFIG_FILE." >&2
  return 64
fi

if [[ ! "${TAGWERK_BUNDLE_ID:-}" =~ '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' ]]; then
  echo "Set a valid TAGWERK_BUNDLE_ID in $CONFIG_FILE." >&2
  return 64
fi

if [[ -n "$JIRA_OAUTH_ORIGIN" && ! "$JIRA_OAUTH_ORIGIN" =~ '^https://[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' ]]; then
  echo "JIRA_OAUTH_ORIGIN must be an HTTPS origin without a path, credentials or port." >&2
  return 64
fi

BUILD_SETTINGS=(
  "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM"
  "TAGWERK_BUNDLE_ID=$TAGWERK_BUNDLE_ID"
  "GITHUB_CLIENT_ID=${GITHUB_CLIENT_ID:-}"
  "JIRA_OAUTH_ORIGIN=${JIRA_OAUTH_ORIGIN:-}"
)

# Apple Watch: the watch targets (app/project-watch.yml) join the project only when WATCH_ENABLED=1. Until the one-time signing
# in Xcode is done (README, "Apple Watch"), leave it unset: the device build then signs the phone app alone and keeps working.
# WATCH_DEVICE_ID is optional (see "xcrun devicectl list devices") and only used by install-dev.sh for a direct watch install.
if [[ -n "$WATCH_ENABLED" && ! "$WATCH_ENABLED" =~ '^[01]$' ]]; then
  echo "WATCH_ENABLED in $CONFIG_FILE must be 0 or 1." >&2
  return 64
fi
if [[ -n "$WATCH_DEVICE_ID" && ! "$WATCH_DEVICE_ID" =~ '^[A-Za-z0-9-]+$' ]]; then
  echo "WATCH_DEVICE_ID in $CONFIG_FILE is not a valid device identifier." >&2
  return 64
fi
# Read by xcodegen (project.yml, "include ... enable"); an inherited value must not turn the watch on behind the config's back.
if [[ "$WATCH_ENABLED" == "1" ]]; then export TAGWERK_WATCH=1; else unset TAGWERK_WATCH; fi

# Xcode can discard the account when the protected keychain is inaccessible.
# A logged-in, unlocked console normally omits CGSSessionScreenIsLocked.
console_session_unlocked() {
  /usr/bin/python3 -c '
import os, plistlib, sys

try:
    registry = plistlib.loads(sys.stdin.buffer.read())
    if isinstance(registry, list):
        registry = registry[0]
    sessions = registry["IOConsoleUsers"]
    active = [s for s in sessions if s.get("kCGSSessionOnConsoleKey") is True]
    unlocked = (
        len(active) == 1
        and active[0].get("kCGSSessionUserIDKey") == os.getuid()
        and active[0].get("kCGSessionLoginDoneKey") is True
        and active[0].get("CGSSessionScreenIsLocked", False) is False
    )
except (ValueError, KeyError, TypeError, IndexError, AttributeError, plistlib.InvalidFileException):
    unlocked = False
sys.exit(0 if unlocked else 1)
'
}

can_update_provisioning() {
  setopt localoptions pipefail
  /usr/sbin/ioreg -a -n Root -d1 | console_session_unlocked
}
