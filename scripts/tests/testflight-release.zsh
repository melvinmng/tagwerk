#!/bin/zsh
# Exercise the release flow with local fixtures and no Apple or GitHub access.
set -euo pipefail
umask 077
root=${0:A:h:h:h}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export HOME="$tmp" PATH="$tmp/bin:$PATH"
unset JIRA_CLIENT_ID JIRA_CLIENT_SECRET JIRA_TESTED_MAIN JIRA_ISSUE_ACCESS JIRA_BOARD_ACCESS EXPECT_INTERNAL HEAD_FIXTURE
mkdir bin
cp "$root/scripts/"{testflight-release,install-config}.zsh bin/
mkdir -p "$HOME/Library/Application Support/Tagwerk"
cat >"$HOME/Library/Application Support/Tagwerk/config" <<'CONFIG'
DEVICE_ID=test-device
TAGWERK_BUNDLE_ID=com.melvinmng.tagwerk
DEVELOPMENT_TEAM=ABCDEFGHIJ
GITHUB_CLIENT_ID=test
JIRA_OAUTH_ORIGIN=https://device.example.invalid
CONFIG
target_dir="$HOME/Library/Application Support/Tagwerk/Telemetry"
mkdir "$target_dir"
plutil -create xml1 "$target_dir/target.plist"
plutil -insert host -string receiver.example.ts.net "$target_dir/target.plist"
export JIRA_OAUTH_ORIGIN=https://inherited.example.invalid JIRA_ORIGIN=https://other.example.invalid
cat >>bin/install-config.zsh <<'STUB'
can_update_provisioning() { [[ ! -e $HOME/locked ]]; }
STUB
cat >bin/git <<'STUB'
#!/bin/zsh
# This also runs in --check and --dry-run, which never call the archiver.
if [[ ${EXPECT_INTERNAL:-false} == false && ( -n ${JIRA_OAUTH_ORIGIN:-} || -n ${JIRA_ORIGIN:-} ) ]]; then
  print -u2 "Unexpected Jira origin in the release environment."
  exit 1
fi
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
printf '#!/bin/zsh\n/usr/bin/python3 -I telemetry_config.py generate\n' >bin/xcodegen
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
arguments=()
for arg in "$@"; do
  if [[ $arg == JIRA_OAUTH_ORIGIN=* ]]; then arguments+=("$arg"); fi
done
expected=""
if [[ ${EXPECT_INTERNAL:-false} == true ]]; then expected=https://login.example.org; fi
[[ ${#arguments} == 1 && $arguments[1] == "JIRA_OAUTH_ORIGIN=$expected" ]]
[[ " $* " == *" TAGWERK_CLOUD=YES "* ]]
while [[ $1 != -archivePath ]]; do shift; done
app="$2/Products/Applications/Tagwerk.app"
[[ $(plutil -extract ITSAppUsesNonExemptEncryption raw Tagwerk/Info.plist) == false ]]
mkdir -p "$app/PlugIns"
cp Tagwerk/* "$app/"
cp build/TelemetryTarget.plist "$app/"
plutil -replace TagwerkCloudContainer -string iCloud.com.melvinmng.tagwerk "$app/Info.plist"
if [[ -f $HOME/wrong-cloud-container ]]; then
  plutil -replace TagwerkCloudContainer -string iCloud.com.example.other "$app/Info.plist"
fi
if [[ -e $HOME/wrong-origin ]]; then expected=https://unexpected.example.invalid; fi
plutil -replace JiraOAuthOrigin -string "$expected" "$app/Info.plist"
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
cp "$root/app/telemetry_config.py" app/
mkdir app/TelemetryTest
cp "$root/app/TelemetryTest/PrivacyInfo.xcprivacy" app/TelemetryTest/
release="$tmp/bin/testflight-release.zsh"
state="$HOME/Library/Developer/Tagwerk/TestFlight"
target="$target_dir/target.plist"
mandatory="$target_dir/require-approval.plist"
chmod 0644 "$target"
if "$release" --check; then exit 1; fi
chmod 0600 "$target"
mv "$target" actual
ln -s "$tmp/actual" "$target"
if "$release" --check; then exit 1; fi
rm "$target"
mv actual "$target"
plutil -create xml1 "$mandatory"
plutil -insert policy -string funnel-v1 "$mandatory"
if "$release" --check; then exit 1; fi
if "$release" --upload <<< UPLOAD; then exit 1; fi
[[ ! -e calls && ! -e $state/last-build ]]
mv "$mandatory" mandatory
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
# Simulate a paused archive from an older release script. A fresh build setting
# must never be treated as evidence about the contents of an existing archive.
paused="$state/Build-5/Tagwerk.xcarchive/Products/Applications/Tagwerk.app/Info.plist"
before=$(<calls)
telemetry="${paused:h}/TelemetryTarget.plist"
mv mandatory "$mandatory"
if "$release" --auto; then exit 1; fi
[[ $(<calls) == "$before" && ! -e $state/upload-pending ]]
mv "$mandatory" mandatory
plutil -replace host -string unexpected.example.ts.net "$telemetry"
if "$release" --auto >resume.log 2>&1; then exit 1; fi
grep -q 'Telemetry target' resume.log
if grep -q 'ts.net' resume.log; then exit 1; fi
[[ $(<calls) == "$before" && ! -e $state/upload-pending ]]
plutil -replace host -string receiver.example.ts.net "$telemetry"
plutil -insert approval -string funnel-v1 "$telemetry"
if "$release" --auto; then exit 1; fi
plutil -remove approval "$telemetry"
plutil -replace JiraOAuthOrigin -string https://unexpected.example.invalid "$paused"
if "$release" --auto >resume.log 2>&1; then exit 1; fi
grep -q 'Unexpected Jira origin' resume.log
if grep -q 'example.invalid' resume.log; then exit 1; fi
[[ $(<calls) == "$before" && ! -e $state/upload-pending && -f $state/Build-5/ready ]]
plutil -replace JiraOAuthOrigin -bool false "$paused"
if "$release" --auto; then exit 1; fi
[[ $(<calls) == "$before" && ! -e $state/upload-pending ]]
plutil -remove JiraOAuthOrigin "$paused"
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

# A build can ignore an override. Check the signed result before either regular export path.
touch wrong-origin
for mode in --upload --auto; do
  : > calls
  if HEAD_FIXTURE="bad-$mode" "$release" "$mode" <<< UPLOAD >rejected.log 2>&1; then exit 1; fi
  grep -q 'Unexpected Jira origin in shared TestFlight archive' rejected.log
  if grep -q 'example.invalid' rejected.log; then exit 1; fi
  [[ $(<calls) == -project && ! -e $state/upload-pending && $(<"$state/last-uploaded") == next ]]
  [[ ! -e "$state/Build-$(<"$state/last-build")/ready" ]]
done
rm wrong-origin

# Only an exact operator approval enables the signed resource and matching privacy manifest.
export HEAD_FIXTURE=0123456789abcdef0123456789abcdef01234567
number=$(( $(<"$state/last-build") + 1 ))
mv mandatory "$mandatory"
if "$release" --auto; then exit 1; fi
review="$target_dir/approval.plist"
cp "$target_dir/target.plist" "$review"
plutil -insert release -string "1.0:$number" "$review"
plutil -insert approval -string funnel-v1 "$review"
plutil -insert commit -string wrong "$review"
if "$release" --check; then exit 1; fi
plutil -replace commit -string "$HEAD_FIXTURE" "$review"
chmod 0644 "$review"
if "$release" --check; then exit 1; fi
chmod 0600 "$review"
mv "$review" actual
ln -s "$tmp/actual" "$review"
if "$release" --check; then exit 1; fi
rm "$review"
mv actual "$review"
"$release" --check
touch lock-after
"$release" --auto && exit 1 || [[ $? == 75 ]]
rm locked lock-after
candidate="$state/Build-$number/Tagwerk.xcarchive/Products/Applications/Tagwerk.app"
[[ $(plutil -extract release raw "$candidate/TelemetryTarget.plist") == "1.0:$number" ]]
cmp "$candidate/PrivacyInfo.xcprivacy" app/Tagwerk/PrivacyInfo.xcprivacy && exit 1
mv "$review" "$review.held"
if "$release" --auto; then exit 1; fi
[[ ! -e "$state/upload-pending" ]]
mv "$review.held" "$review"
cp app/Tagwerk/PrivacyInfo.xcprivacy "$candidate/PrivacyInfo.xcprivacy"
if "$release" --auto; then exit 1; fi
cp app/TelemetryTest/PrivacyInfo.xcprivacy "$candidate/PrivacyInfo.xcprivacy"
"$release" --auto
[[ $(<"$state/last-uploaded") == "$HEAD_FIXTURE" ]]
rm "$review" "$mandatory"

# Keep private uploads isolated from the regular release history.
export HOME="$tmp/internal" HEAD_FIXTURE=verified EXPECT_INTERNAL=true JIRA_BOARD_ACCESS=read
unset JIRA_ORIGIN
mkdir -p "$HOME/Library/Application Support/Tagwerk"
cp "$tmp/Library/Application Support/Tagwerk/config" "$HOME/Library/Application Support/Tagwerk/config"
cp -R "$target_dir" "$HOME/Library/Application Support/Tagwerk/"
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
