#!/bin/zsh
# Manual upload only. Never assign a build, invite testers or submit for review.
set -euo pipefail
umask 077
fail() { print -u2 -- "$1"; exit 1; }
mode=${1:---check}
[[ $# -le 1 && ( $mode == --check || $mode == --upload ) ]] || fail "Usage: $0 [--check|--upload]"
scripts=${0:A:h}
source "$scripts/install-config.zsh"
unset TAGWERK_WATCH
[[ $TAGWERK_BUNDLE_ID == com.melvinmng.tagwerk && -n $GITHUB_CLIENT_ID ]] || fail "Check the release bundle ID and client ID."
require_console() { can_update_provisioning || fail "Unlock this Mac and try again."; }
require_console
remote=$(git remote get-url origin)
[[ $remote == https://github.com/melvinmng/tagwerk.git || $remote == git@github.com:melvinmng/tagwerk.git ]] || fail "Unexpected origin."
root="$HOME/Library/Developer/Tagwerk/TestFlight"
mkdir -p "$root"
zmodload zsh/system
touch "$root/release.lock"
zsystem flock -t 0 -f lock_fd "$root/release.lock" || fail "Another release is running."
git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main
commit=$(git rev-parse --verify 'refs/remotes/origin/main^{commit}')
last=2
if [[ -f $root/last-build ]]; then
  last=$(<"$root/last-build")
  [[ $last == <2-9999> ]] || fail "Invalid last-build counter."
fi
number=$((last + 1))
(( number <= 9999 )) || fail "Build number limit reached."
print "origin/main $commit | $TAGWERK_BUNDLE_ID | team $DEVELOPMENT_TEAM | build $number"
temp=$(mktemp -d "$root/work.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
git archive "$commit" app | tar -xf - -C "$temp"
cd "$temp/app"
require_console
xcodegen generate
for target in Tagwerk TagwerkWidget TagwerkShare; do
  [[ -f $target/PrivacyInfo.xcprivacy ]] || fail "Missing $target privacy manifest on origin/main. Merge the release fixes first."
  plutil -lint "$target/PrivacyInfo.xcprivacy"
  plutil -replace CFBundleVersion -string "$number" "$target/Info.plist"
done
plutil -extract NSSpeechRecognitionUsageDescription raw Tagwerk/Info.plist >/dev/null || fail "Missing speech recognition purpose on origin/main."
version=$(plutil -extract CFBundleShortVersionString raw Tagwerk/Info.plist)
print "Version $version prepared."
[[ $mode == --upload ]] || { print "Check complete. No archive or upload."; exit 0; }
read -r "answer?Type UPLOAD to archive and upload this commit to Apple: "
[[ $answer == UPLOAD ]] || fail "Cancelled."
require_console
run="$root/Build-$number"
mkdir "$run"
print "$number" > "$root/last-build.tmp"
mv "$root/last-build.tmp" "$root/last-build"
print "$commit" > "$run/commit"
archive="$run/Tagwerk.xcarchive"
print "Archiving. Logs: $run"
xcodebuild -project Tagwerk.xcodeproj -scheme Tagwerk -configuration Release \
  -destination generic/platform=iOS -archivePath "$archive" -derivedDataPath "$temp/DerivedData" \
  -jobs 4 -allowProvisioningUpdates "${BUILD_SETTINGS[@]}" archive >"$run/archive.log" 2>&1 || fail "Archive failed. See $run/archive.log"
app="$archive/Products/Applications/Tagwerk.app"
codesign --verify --deep --strict "$app"
for pair in ".:app" "PlugIns/TagwerkWidget.appex:widget" "PlugIns/TagwerkShare.appex:share"; do
  bundle="$app/${pair%:*}"
  suffix=${pair#*:}
  identifier=$TAGWERK_BUNDLE_ID
  if [[ $suffix != app ]]; then identifier+=".$suffix"; fi
  [[ -f $bundle/PrivacyInfo.xcprivacy && $(plutil -extract CFBundleIdentifier raw "$bundle/Info.plist") == $identifier &&
     $(plutil -extract CFBundleVersion raw "$bundle/Info.plist") == $number &&
     $(plutil -extract CFBundleShortVersionString raw "$bundle/Info.plist") == $version ]] || fail "Invalid archived bundle: $bundle"
done
/usr/bin/python3 - "$DEVELOPMENT_TEAM" "$run/upload.plist" <<'PY'
import plistlib, sys
with open(sys.argv[2], "wb") as stream:
    plistlib.dump(dict(method="app-store-connect", destination="upload", teamID=sys.argv[1],
                       signingStyle="automatic", manageAppVersionAndBuildNumber=False,
                       testFlightInternalTestingOnly=False, uploadSymbols=False), stream)
PY
require_console
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$run/upload.plist" \
  -exportPath "$run/export" -allowProvisioningUpdates >"$run/upload.log" 2>&1 || fail "Check Apple and $run/upload.log before retrying."
print "Upload completed. Check processing in TestFlight. No review or invitations requested."
