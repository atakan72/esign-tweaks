#!/bin/bash
# build-app.sh <slug> <git-url> <sha> <project-or-workspace> <scheme>: unsigned Release build -> out/<slug>.ipa + .json
set -euo pipefail
slug=$1 url=$2 sha=$3 proj=$4 scheme=$5
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/out" "$root/build"
git init -q "$root/build/$slug"
cd "$root/build/$slug"
git fetch -q --depth 1 "$url" "$sha" && git checkout -q FETCH_HEAD
git submodule update -q --init --recursive --depth 1
[ -e "$proj" ] || bash "$root/scripts/prepare-project.sh"  # generated projects (XcodeGen/Tuist/CocoaPods)
kind=-project; [[ "$proj" == *.xcworkspace ]] && kind=-workspace
xcodebuild $kind "$proj" -scheme "$scheme" -configuration Release -sdk iphoneos -destination generic/platform=iOS \
  -derivedDataPath "$root/build/dd-$slug" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  SWIFT_OPTIMIZATION_LEVEL=-Onone `# ponytail: Xcode 26.3 optimizer crashes on IceCubes MediaUI; drop when fixed` \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -solver-scope-threshold=10000000 -Xfrontend -solver-memory-threshold=4000000000' `# big SwiftUI bodies: "unable to type-check in reasonable time"` \
  build > "$root/build/$slug.log" 2>&1 || { grep -E "error:|\*\* BUILD FAILED" "$root/build/$slug.log" | cut -c1-400 | head -n 25; tail -n 25 "$root/build/$slug.log" | cut -c1-300; exit 1; }
app=$(find "$root/build/dd-$slug/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' | head -n 1)
[ -n "$app" ] || { echo "no .app built"; exit 1; }
rm -rf "$root/build/pay-$slug" && mkdir -p "$root/build/pay-$slug/Payload"
cp -R "$app" "$root/build/pay-$slug/Payload/"
(cd "$root/build/pay-$slug" && zip -qry "$root/out/$slug.ipa" Payload)
python3 - "$app/Info.plist" "$slug" "$url" > "$root/out/$slug.json" <<'EOF'
import json, plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
print(json.dumps({"slug": sys.argv[2], "repo": sys.argv[3], "bundle": p["CFBundleIdentifier"],
                  "name": p.get("CFBundleDisplayName") or p.get("CFBundleName"),
                  "version": p.get("CFBundleShortVersionString", "1.0")}))
EOF
cat "$root/out/$slug.json"
