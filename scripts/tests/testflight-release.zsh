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
BUILD_SETTINGS=(DEVELOPMENT_TEAM=ABCDEFGHIJ)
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
for tool in codesign xcodegen; do
  printf '#!/bin/zsh\nexit 0\n' >bin/$tool
done
cat >bin/xcodebuild <<'STUB'
#!/bin/zsh
set -eu
echo "$1" >> "$HOME/calls"
if [[ $1 == -exportArchive ]]; then
  [[ $(plutil -extract destination raw "$5") == upload ]]
  [[ ! -e $HOME/upload-error ]]
  exit
fi
while [[ $1 != -archivePath ]]; do shift; done
app="$2/Products/Applications/Tagwerk.app"
[[ $(plutil -extract ITSAppUsesNonExemptEncryption raw Tagwerk/Info.plist) == false ]]
mkdir -p "$app/PlugIns"
cp Tagwerk/* "$app/"
cp -R TagwerkWidget "$app/PlugIns/TagwerkWidget.appex"
cp -R TagwerkShare "$app/PlugIns/TagwerkShare.appex"
if [[ -f $HOME/lock-after ]]; then touch "$HOME/locked"; fi
STUB
chmod +x bin/*
for pair in Tagwerk: TagwerkWidget:.widget TagwerkShare:.share; do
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
echo "TestFlight release tests passed."
