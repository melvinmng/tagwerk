#!/bin/zsh
# Upload from main. App Store Connect handles internal distribution. Never assign a build, invite testers or submit for review.
set -euo pipefail
umask 077
fail() { print -u2 -- "$1"; exit 1; }
mode=${1:---check}
[[ $# -le 1 && ( $mode == --check || $mode == --upload || $mode == --auto || $mode == --dry-run || $mode == --upload-jira-internal ) ]] ||
  fail "Usage: $0 [--check|--upload|--upload-jira-internal|--auto|--dry-run]"
scripts=${0:A:h}
[[ -z ${JIRA_CLIENT_SECRET:-} && -z ${JIRA_CLIENT_ID:-} ]] || fail "Jira OAuth credentials belong on the service, never in the release environment."
source "$scripts/install-config.zsh"
unset TAGWERK_WATCH JIRA_OAUTH_ORIGIN
# The device installer and the release job share a config file. Only an explicit
# internal upload may supply its own service, independent of the device setting.
if [[ $mode != --upload-jira-internal ]]; then unset JIRA_ORIGIN; fi
BUILD_SETTINGS=("${(@)BUILD_SETTINGS:#JIRA_OAUTH_ORIGIN=*}" "JIRA_OAUTH_ORIGIN=${JIRA_ORIGIN:-}")
[[ $TAGWERK_BUNDLE_ID == com.melvinmng.tagwerk && -n $GITHUB_CLIENT_ID ]] || fail "Check the release bundle ID and client ID."
require_console() { can_update_provisioning || { print -u2 "Deferred until the console is unlocked."; exit 75; }; }
[[ $mode == --dry-run ]] || require_console
remote=$(git remote get-url origin)
[[ $remote == https://github.com/melvinmng/tagwerk.git || $remote == git@github.com:melvinmng/tagwerk.git ]] || fail "Unexpected origin."
root="$HOME/Library/Developer/Tagwerk/TestFlight"
if [[ $mode != --dry-run ]]; then
  mkdir -p "$root"
  zmodload zsh/system
  touch "$root/release.lock"
  zsystem flock -t 0 -f lock_fd "$root/release.lock" || fail "Another release is running."
  git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main
fi
commit=$(git rev-parse --verify 'refs/remotes/origin/main^{commit}')
internalOnly=false
if [[ $mode == --upload-jira-internal ]]; then
  [[ ${JIRA_TESTED_MAIN:-} == "$commit" ]] || fail "Check CI and pin the tested origin/main commit in JIRA_TESTED_MAIN."
  [[ -n ${JIRA_ORIGIN:-} ]] || fail "Set the public Jira HTTPS origin for this internal upload."
  internalOnly=true
  check_jira() {
    env -i PATH="$PATH" JIRA_ORIGIN="$JIRA_ORIGIN" JIRA_ISSUE_ACCESS="${JIRA_ISSUE_ACCESS-read}" \
      JIRA_BOARD_ACCESS="${JIRA_BOARD_ACCESS-none}" node "$scripts/../services/jira-oauth/preflight.mjs" ||
      fail "Jira HTTPS preflight failed. Upload cancelled."
  }
fi
if [[ $mode == --auto || $mode == --dry-run ]]; then
  previous=$(<"$root/last-uploaded")
  git merge-base --is-ancestor "$previous" "$commit" || fail "Review the release baseline and main history."
  if git diff --quiet "$previous" "$commit" -- app/Tagwerk app/telemetry_config.py app/TelemetryTest/PrivacyInfo.xcprivacy app/Design/Colors.xcassets app/TagwerkWidget app/TagwerkShare app/TagwerkFocusMonitor app/project.yml \
      ':(glob)app/Packages/*/Sources/**' ':(glob)app/Packages/*/Package.*' ':(exclude,glob)**/*.md'; then
    [[ $mode == --auto ]] || print "No app changes at $commit."
    exit 0
  else
    [[ $? == 1 ]] || fail "Cannot compare app sources."
  fi
  [[ $mode != --dry-run ]] || { print "App changes at $commit. No build or upload."; exit 0; }
fi
[[ ! -e $root/upload-pending ]] || fail "Verify the pending upload in App Store Connect before retrying."
last=2
if [[ -f $root/last-build ]]; then
  last=$(<"$root/last-build")
  [[ $last == <2-9999> ]] || fail "Invalid last-build counter."
fi
number=$((last + 1))
(( number <= 9999 )) || fail "Build number limit reached."
run="$root/Build-$last"
if [[ $internalOnly == true ]]; then
  if [[ -f $run/commit && -f $root/last-uploaded && $(<"$run/commit") == "$commit" &&
        $(<"$root/last-uploaded") == "$commit" && -f $run/upload.log ]] &&
      [[ $(plutil -extract JiraOAuthOrigin raw "$run/Tagwerk.xcarchive/Products/Applications/Tagwerk.app/Info.plist" 2>/dev/null) == "$JIRA_ORIGIN" ]]; then
    fail "This commit and Jira origin have already been uploaded. Check TestFlight before creating another build."
  fi
  check_jira
fi
# Re-read the pinned configuration verifier even when resuming an existing signed archive.
temp=$(mktemp -d "$root/work.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
git archive "$commit" app | tar -xf - -C "$temp"
if [[ $mode == --auto && -f $run/commit && $(<"$run/commit") == "$commit" ]]; then
  [[ -f $run/ready ]] || fail "Previous archive failed. Check $run before a manual retry."
  number=$last
  print "Resuming build $number at $commit."
  version=$(<"$run/ready")
  archive="$run/Tagwerk.xcarchive"
else
  print "origin/main $commit | $TAGWERK_BUNDLE_ID | team $DEVELOPMENT_TEAM | build $number"
  cd "$temp/app"
  require_console
  xcodegen generate
  for target in Tagwerk TagwerkWidget TagwerkShare TagwerkFocusMonitor; do
    [[ -f $target/PrivacyInfo.xcprivacy ]] || fail "Missing $target privacy manifest on origin/main. Merge the release fixes first."
    plutil -lint "$target/PrivacyInfo.xcprivacy"
    plutil -replace CFBundleVersion -string "$number" "$target/Info.plist"
  done
  plutil -extract NSSpeechRecognitionUsageDescription raw Tagwerk/Info.plist >/dev/null || fail "Missing speech recognition purpose on origin/main."
  # The current app uses only platform encryption. Preserve any explicit future declaration.
  if ! plutil -extract ITSAppUsesNonExemptEncryption raw Tagwerk/Info.plist >/dev/null 2>&1; then
    plutil -insert ITSAppUsesNonExemptEncryption -bool NO Tagwerk/Info.plist
  fi
  version=$(plutil -extract CFBundleShortVersionString raw Tagwerk/Info.plist)
  /usr/bin/python3 -I telemetry_config.py prepare "$commit" "$version" "$number" "$internalOnly"
  print "Version $version prepared."
  [[ $mode != --check ]] || { print "Check complete. No archive or upload."; exit 0; }
  if [[ $mode == --upload || $internalOnly == true ]]; then
    read -r "answer?Type UPLOAD to archive and upload this commit to Apple: "
    [[ $answer == UPLOAD ]] || fail "Cancelled."
  fi
  require_console
  run="$root/Build-$number"
  mkdir "$run"
  print "$number" > "$root/last-build.tmp"
  mv "$root/last-build.tmp" "$root/last-build"
  print "$commit" > "$run/commit"
  archive="$run/Tagwerk.xcarchive"
  can_update_provisioning || { mv "$run/commit" "$run/deferred"; exit 75; }
  print "Archiving. Logs: $run"
  xcodebuild -project Tagwerk.xcodeproj -scheme Tagwerk -configuration Release \
    -destination generic/platform=iOS -archivePath "$archive" -derivedDataPath "$temp/DerivedData" \
    -jobs 4 -allowProvisioningUpdates "${BUILD_SETTINGS[@]}" TAGWERK_CLOUD=YES archive >"$run/archive.log" 2>&1 || fail "Archive failed. See $run/archive.log"
fi
app="$archive/Products/Applications/Tagwerk.app"
codesign --verify --deep --strict "$app"
for pair in ".:app" "PlugIns/TagwerkWidget.appex:widget" "PlugIns/TagwerkShare.appex:share" "PlugIns/TagwerkFocusMonitor.appex:focusmonitor"; do
  bundle="$app/${pair%:*}"
  suffix=${pair#*:}
  identifier=$TAGWERK_BUNDLE_ID
  if [[ $suffix != app ]]; then identifier+=".$suffix"; fi
  [[ -f $bundle/PrivacyInfo.xcprivacy && $(plutil -extract CFBundleIdentifier raw "$bundle/Info.plist") == $identifier &&
     $(plutil -extract CFBundleVersion raw "$bundle/Info.plist") == $number &&
     $(plutil -extract CFBundleShortVersionString raw "$bundle/Info.plist") == $version ]] || fail "Invalid archived bundle: $bundle"
  if [[ $suffix == app || $suffix == focusmonitor ]]; then
    codesign -d --entitlements - --xml "$bundle" 2>/dev/null | /usr/bin/python3 -c '
import plistlib, sys
entitlements = plistlib.loads(sys.stdin.buffer.read())
if entitlements.get("com.apple.developer.family-controls") is not True:
    sys.exit("Missing Family Controls entitlement")
if "group." + sys.argv[1] not in entitlements.get("com.apple.security.application-groups", []):
    sys.exit("Missing shared App Group")
if sys.argv[2] == "app":
    container = "iCloud." + sys.argv[1]
    if "CloudKit" not in entitlements.get("com.apple.developer.icloud-services", []):
        sys.exit("Missing CloudKit service")
    if container not in entitlements.get("com.apple.developer.icloud-container-identifiers", []):
        sys.exit("Missing signed iCloud container")
    with open(sys.argv[3], "rb") as info:
        metadata = plistlib.load(info)
    if metadata.get("TagwerkCloudContainer") != container:
        sys.exit("Incorrect runtime iCloud container")
    # A resumed archive can predate the current build settings.
    if sys.argv[4] != "true" and metadata.get("JiraOAuthOrigin", "") != "":
        sys.exit("Unexpected Jira origin in shared TestFlight archive")
' "$TAGWERK_BUNDLE_ID" "$suffix" "$bundle/Info.plist" "$internalOnly" || fail "Invalid archive configuration: $bundle"
  fi
done
/usr/bin/python3 -I "$temp/app/telemetry_config.py" verify "$commit" "$version" "$number" "$internalOnly" "$app"
if [[ $internalOnly == true ]]; then
  [[ $(plutil -extract JiraOAuthOrigin raw "$app/Info.plist") == "$JIRA_ORIGIN" ]] || fail "The signed app has the wrong Jira origin."
  check_jira
fi
/usr/bin/python3 - "$DEVELOPMENT_TEAM" "$run/upload.plist" "$internalOnly" <<'PY'
import plistlib, sys
with open(sys.argv[2], "wb") as stream:
    plistlib.dump(dict(method="app-store-connect", destination="upload", teamID=sys.argv[1],
                       signingStyle="automatic", manageAppVersionAndBuildNumber=False,
                       testFlightInternalTestingOnly=sys.argv[3] == "true", uploadSymbols=False), stream)
PY
# A paused private archive must never be resumed by a regular automatic export.
if [[ $internalOnly == false ]]; then print "$version" > "$run/ready"; fi
require_console
print "$number" > "$root/upload-pending"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$run/upload.plist" \
  -exportPath "$run/export" -allowProvisioningUpdates >"$run/upload.log" 2>&1 || fail "Check Apple and $run/upload.log before retrying."
print "$commit" > "$root/last-uploaded.tmp"
mv "$root/last-uploaded.tmp" "$root/last-uploaded"
rm "$root/upload-pending"
if [[ $internalOnly == false ]]; then rm "$run/ready"; fi
print "Upload completed. Check processing in TestFlight. No review or invitations requested."
