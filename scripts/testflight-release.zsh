#!/bin/zsh
# Upload from main. App Store Connect handles internal distribution. Never assign a build, invite testers or submit for review.
set -euo pipefail
umask 077
fail() { print -u2 -- "$1"; exit 1; }
mode=${1:---check}
[[ $# -le 1 && ( $mode == --check || $mode == --upload || $mode == --auto || $mode == --dry-run ) ]] || fail "Usage: $0 [--check|--upload|--auto|--dry-run]"
scripts=${0:A:h}
source "$scripts/install-config.zsh"
unset TAGWERK_WATCH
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
if [[ $mode == --auto || $mode == --dry-run ]]; then
  previous=$(<"$root/last-uploaded")
  git merge-base --is-ancestor "$previous" "$commit" || fail "Review the release baseline and main history."
  if git diff --quiet "$previous" "$commit" -- app/Tagwerk app/Design/Colors.xcassets app/TagwerkWidget app/TagwerkShare app/TagwerkFocusMonitor app/project.yml \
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
if [[ $mode == --auto && -f $run/commit && $(<"$run/commit") == "$commit" ]]; then
  [[ -f $run/ready ]] || fail "Previous archive failed. Check $run before a manual retry."
  number=$last
  print "Resuming build $number at $commit."
  version=$(<"$run/ready")
  archive="$run/Tagwerk.xcarchive"
else
  print "origin/main $commit | $TAGWERK_BUNDLE_ID | team $DEVELOPMENT_TEAM | build $number"
  temp=$(mktemp -d "$root/work.XXXXXXXX")
  trap 'rm -rf -- "$temp"' EXIT
  git archive "$commit" app | tar -xf - -C "$temp"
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
  print "Version $version prepared."
  [[ $mode != --check ]] || { print "Check complete. No archive or upload."; exit 0; }
  if [[ $mode == --upload ]]; then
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
    -jobs 4 -allowProvisioningUpdates "${BUILD_SETTINGS[@]}" archive >"$run/archive.log" 2>&1 || fail "Archive failed. See $run/archive.log"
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
' "$TAGWERK_BUNDLE_ID" || fail "Invalid focus entitlements: $bundle"
  fi
done
/usr/bin/python3 - "$DEVELOPMENT_TEAM" "$run/upload.plist" <<'PY'
import plistlib, sys
with open(sys.argv[2], "wb") as stream:
    plistlib.dump(dict(method="app-store-connect", destination="upload", teamID=sys.argv[1],
                       signingStyle="automatic", manageAppVersionAndBuildNumber=False,
                       testFlightInternalTestingOnly=False, uploadSymbols=False), stream)
PY
print "$version" > "$run/ready"
require_console
print "$number" > "$root/upload-pending"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$run/upload.plist" \
  -exportPath "$run/export" -allowProvisioningUpdates >"$run/upload.log" 2>&1 || fail "Check Apple and $run/upload.log before retrying."
print "$commit" > "$root/last-uploaded.tmp"
mv "$root/last-uploaded.tmp" "$root/last-uploaded"
rm "$root/upload-pending" "$run/ready"
print "Upload completed. Check processing in TestFlight. No review or invitations requested."
