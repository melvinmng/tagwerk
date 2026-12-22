#!/bin/zsh
# Install an isolated, user-scoped release job. The initial baseline must already be on TestFlight.
set -euo pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export GIT_TERMINAL_PROMPT=0
scripts=${0:A:h}
root="$HOME/Library/Developer/Tagwerk/TestFlight"
label=de.tagwerk.testflight
domain=gui/$(id -u)
plist="$HOME/Library/LaunchAgents/$label.plist"
origin=https://github.com/melvinmng/tagwerk.git
source "$scripts/install-config.zsh"
[[ -n $GITHUB_CLIENT_ID && $TAGWERK_BUNDLE_ID == com.melvinmng.tagwerk ]]
command -v xcodegen >/dev/null
mkdir -p "$root/automation" "${plist:h}"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  print -u2 "Wait for any release to finish and unload $label before reinstalling."
  exit 1
fi
if [[ ! -d "$root/repository.git" ]]; then
  git init --bare "$root/repository.git"
  git -C "$root/repository.git" remote add origin "$origin"
fi
cd "$root/repository.git"
[[ $(git remote get-url origin) == "$origin" ]]
git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main
if [[ ! -f "$root/last-uploaded" ]]; then
  [[ $# == 1 && $1 =~ '^[0-9a-f]{40}$' ]] || { print -u2 "Pass the last uploaded main commit as a full SHA."; exit 1; }
  git merge-base --is-ancestor "$1" refs/remotes/origin/main
  print "$1" > "$root/last-uploaded"
fi
install -m 700 "$scripts/"{testflight-release,install-config}.zsh "$root/automation/"
"$root/automation/testflight-release.zsh" --dry-run
/usr/bin/python3 - "$root" "$label" "$plist" <<'PY'
import os, plistlib, sys
root, label, plist = sys.argv[1:]
config = dict(Label=label, RunAtLoad=True, StartInterval=300, Nice=10,
              WorkingDirectory=root + "/repository.git",
              ProgramArguments=[root + "/automation/testflight-release.zsh", "--auto"],
              EnvironmentVariables=dict(PATH=os.environ["PATH"], GIT_TERMINAL_PROMPT="0"),
              StandardOutPath=root + "/automation.log", StandardErrorPath=root + "/automation.log")
with open(plist + ".tmp", "wb") as stream:
    plistlib.dump(config, stream)
os.replace(plist + ".tmp", plist)
PY
plutil -lint "$plist"
launchctl bootstrap "$domain" "$plist"
launchctl print "$domain/$label" >/dev/null
print "Installed $label."
