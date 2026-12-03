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

BUILD_SETTINGS=(
  "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM"
  "TAGWERK_BUNDLE_ID=$TAGWERK_BUNDLE_ID"
  "GITHUB_CLIENT_ID=${GITHUB_CLIENT_ID:-}"
)
