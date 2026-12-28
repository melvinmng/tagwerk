#!/bin/zsh
# Exercise the release flow with local fixtures and no Apple or GitHub access.
set -euo pipefail
root=${0:A:h:h:h}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export HOME="$tmp" PATH="$tmp/bin:$PATH"
mkdir bin
cp "$root/scripts/testflight-release.zsh" bin/
cat >bin/install-config.zsh <<'CONFIG'
TAGWERK_BUNDLE_ID=com.melvinmng.tagwerk
DEVELOPMENT_TEAM=ABCDEFGHIJ
GITHUB_CLIENT_ID=test
BUILD_SETTINGS=(DEVELOPMENT_TEAM=ABCDEFGHIJ JIRA_OAUTH_ORIGIN=)
can_update_provisioning() { [[ ! -e $HOME/locked ]]; }
CONFIG
cat >bin/git <<'STUB'
#!/bin/zsh
case "$1" in
remote) echo https://github.com/melvinmng/tagwerk.git ;;
fetch) exit 0 ;;
rev-parse) echo "${HEAD_FIXTURE:-test-main}" ;;
merge-base) [[ ! -e $HOME/diverged ]] ;;
diff) [[ "$3" == "${HEAD_FIXTURE:-test-main}" || -e $HOME/docs ]] ;;
archive) tar -cf - app ;;
*) exit 1 ;;
esac
STUB
printf '#!/bin/zsh\nexit 0\n' >bin/xcodegen
cat >bin/codesign <<'STUB'
#!/bin/zsh
[[ "$1" == -d ]] || exit 0
if [[ -f $HOME/missing-entitlement && $@ == *TagwerkFocusMonitor.appex* ]]; then
  print '<plist version="1.0"><dict/></plist>'
  exit 0
fi
print '<plist version="1.0"><dict><key>com.apple.developer.family-controls</key><true/><key>com.apple.security.application-groups</key><array><string>group.com.melvinmng.tagwerk</string></array>'
if [[ $* != *TagwerkFocusMonitor.appex* ]]; then
  if [[ ! -e $HOME/missing-cloud ]]; then
    print '<key>com.apple.developer.icloud-services</key><array><string>CloudKit</string></array>'
  fi
  if [[ ! -e $HOME/missing-signed-container ]]; then
    print '<key>com.apple.developer.icloud-container-identifiers</key><array><string>iCloud.com.melvinmng.tagwerk</string></array>'
  fi
fi
print '</dict></plist>'
STUB
cat >bin/node <<'STUB'
#!/bin/zsh
set -eu
[[ $1 == */services/jira-oauth/preflight.mjs && $JIRA_ORIGIN == https://login.example.org &&
   $JIRA_BOARD_ACCESS == read && $JIRA_ISSUE_ACCESS == read ]]
echo check >> "${0:A:h}/checks"
[[ ! -e ${0:A:h}/unavailable ]]
STUB
cat >bin/xcodebuild <<'STUB'
#!/bin/zsh
set -eu
echo "$1" >> "$HOME/calls"
if [[ $1 == -exportArchive ]]; then
  [[ $(plutil -extract destination raw "$5") == upload ]]
  [[ $(plutil -extract testFlightInternalTestingOnly raw "$5") == ${EXPECT_INTERNAL:-false} ]]
  [[ ! -e $HOME/upload-error ]]
  exit
fi
if [[ ${EXPECT_INTERNAL:-false} == true ]]; then
  arguments=()
  for arg in "$@"; do
    if [[ $arg == JIRA_OAUTH_ORIGIN=* ]]; then arguments+=("$arg"); fi
  done
  [[ ${#arguments} == 1 && $arguments[1] == JIRA_OAUTH_ORIGIN=https://login.example.org ]]
fi
[[ " $* " == *" TAGWERK_CLOUD=YES "* ]]
while [[ $1 != -archivePath ]]; do shift; done
app="$2/Products/Applications/Tagwerk.app"
[[ $(plutil -extract ITSAppUsesNonExemptEncryption raw Tagwerk/Info.plist) == false ]]
mkdir -p "$app/PlugIns"
cp Tagwerk/* "$app/"
plutil -replace TagwerkCloudContainer -string iCloud.com.melvinmng.tagwerk "$app/Info.plist"
if [[ -f $HOME/wrong-cloud-container ]]; then
  plutil -replace TagwerkCloudContainer -string iCloud.com.example.other "$app/Info.plist"
fi
if [[ ${EXPECT_INTERNAL:-false} == true && ! -e $HOME/wrong-origin ]]; then
  plutil -remove JiraOAuthOrigin "$app/Info.plist" 2>/dev/null || true
  plutil -insert JiraOAuthOrigin -string "$JIRA_ORIGIN" "$app/Info.plist"
fi
cp -R TagwerkWidget "$app/PlugIns/TagwerkWidget.appex"
cp -R TagwerkShare "$app/PlugIns/TagwerkShare.appex"
cp -R TagwerkFocusMonitor "$app/PlugIns/TagwerkFocusMonitor.appex"
if [[ -f $HOME/lock-after ]]; then touch "$HOME/locked"; fi
STUB
chmod +x bin/*
for pair in Tagwerk: TagwerkWidget:.widget TagwerkShare:.share TagwerkFocusMonitor:.focusmonitor; do
  folder=app/${pair%:*}
  mkdir -p "$folder"
  cp "$root/$folder/"{PrivacyInfo.xcprivacy,Info.plist} "$folder/"
  plutil -replace CFBundleIdentifier -string "com.melvinmng.tagwerk${pair#*:}" "$folder/Info.plist"
done
release="$tmp/bin/testflight-release.zsh"
state="$HOME/Library/Developer/Tagwerk/TestFlight"
"$release" --check
if "$release" --upload <<< NO; then exit 1; fi
[[ ! -e calls && ! -e $state/last-build ]]
"$release" --upload <<< UPLOAD
[[ $(<calls) == $'-project\n-exportArchive' && $(<"$state/last-build") == 3 ]]
touch lock-after
if "$release" --upload <<< UPLOAD; then exit 1; fi
if "$release" --upload <<< UPLOAD; then exit 1; fi
[[ $(<calls) == $'-project\n-exportArchive\n-project' && $(<"$state/last-build") == 4 ]]
export HEAD_FIXTURE=next
"$release" --auto && exit 1 || [[ $? == 75 ]]
rm locked lock-after
touch diverged
if "$release" --auto; then exit 1; fi
rm diverged
touch docs
"$release" --auto
rm docs
"$release" --dry-run
[[ $(<"$state/last-build") == 4 ]]
touch lock-after
"$release" --auto && exit 1 || [[ $? == 75 ]]
rm locked lock-after
"$release" --auto
"$release" --auto
[[ $(<"$state/last-uploaded") == next && $(<"$state/last-build") == 5 ]]
[[ $(<calls) == $'-project\n-exportArchive\n-project\n-project\n-exportArchive' ]]
export HEAD_FIXTURE=later
touch upload-error
if "$release" --auto; then exit 1; fi
rm upload-error
if "$release" --auto; then exit 1; fi
[[ $(<"$state/upload-pending") == 6 && $(<"$state/last-uploaded") == next ]]
# Incomplete signatures or a mismatched runtime container must stop before export.
rm "$state/upload-pending"
for defect in missing-entitlement missing-cloud missing-signed-container wrong-cloud-container; do
  touch "$defect"
  echo -n > calls
  if "$release" --upload <<< UPLOAD; then exit 1; fi
  [[ $(<calls) == -project && ! -e $state/upload-pending ]]
  rm "$defect"
done

# Keep private uploads isolated from the regular release history.
export HOME="$tmp/internal" HEAD_FIXTURE=verified EXPECT_INTERNAL=true JIRA_BOARD_ACCESS=read
state="$HOME/Library/Developer/Tagwerk/TestFlight"
if "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
export JIRA_TESTED_MAIN=verified
if "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
export JIRA_ORIGIN=https://login.example.org
if JIRA_CLIENT_SECRET=fixture "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
touch bin/unavailable
if "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
rm bin/unavailable
if "$release" --upload-jira-internal <<< NO; then exit 1; fi
[[ ! -e $HOME/calls && ! -e $state/last-build ]]
touch "$HOME/wrong-origin"
if "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
[[ $(<"$HOME/calls") == -project && ! -e $state/Build-3/ready && ! -e $state/upload-pending ]]
rm "$HOME/wrong-origin" bin/checks
"$release" --upload-jira-internal <<< UPLOAD
[[ $(<bin/checks) == $'check\ncheck' && $(<"$state/last-uploaded") == verified && $(<"$state/last-build") == 4 ]]
if "$release" --upload-jira-internal <<< UPLOAD; then exit 1; fi
[[ $(<"$HOME/calls") == $'-project\n-project\n-exportArchive' && ! -e $state/Build-4/ready ]]
echo "TestFlight release tests passed."
