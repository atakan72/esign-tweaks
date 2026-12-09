#!/bin/bash
# build-own.sh: own app "Signieren" (XcodeGen) -> out/signieren.ipa + out/signieren.json, plus a simulator screenshot
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/out" "$root/build"
python3 "$root/scripts/make_blocklist.py"
cd "$root/apps/signieren"
xcodegen generate --quiet
ver="1.${GITHUB_RUN_NUMBER:-0}"
build() {  # $1 sdk, $2 destination, $3 derived data
  xcodebuild -project Signieren.xcodeproj -scheme Signieren -configuration Release -sdk "$1" -destination "$2" \
    -derivedDataPath "$3" MARKETING_VERSION="$ver" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    build > "$root/build/own-$1.log" 2>&1 || { grep -E "error:" "$root/build/own-$1.log" | cut -c1-400 | head -n 30; tail -n 15 "$root/build/own-$1.log"; exit 1; }
}
build iphoneos generic/platform=iOS "$root/build/dd-own"
rm -rf "$root/build/pay-own" && mkdir -p "$root/build/pay-own/Payload"
cp -R "$root/build/dd-own/Build/Products/Release-iphoneos/Signieren.app" "$root/build/pay-own/Payload/"
(cd "$root/build/pay-own" && zip -qry "$root/out/signieren.ipa" Payload)
echo "{\"slug\": \"signieren\", \"repo\": \"https://github.com/${GITHUB_REPOSITORY:-atakan72/esign-tweaks}\", \"bundle\": \"com.atakan.signieren\", \"name\": \"Signieren\", \"version\": \"$ver\"}" > "$root/out/signieren.json"

# look check only: launch in a simulator and take a screenshot (no server there, so it shows the empty state)
build iphonesimulator "generic/platform=iOS Simulator" "$root/build/dd-sim"
udid=$(xcrun simctl list devices available | grep -m1 -oE "iPhone[^(]*\(([0-9A-F-]{36})\)" | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot "$udid"
xcrun simctl install "$udid" "$root/build/dd-sim/Build/Products/Release-iphonesimulator/Signieren.app"
xcrun simctl launch "$udid" com.atakan.signieren
sleep 10
mkdir -p "$root/shots" && xcrun simctl io "$udid" screenshot "$root/shots/signieren.png"
