#!/bin/bash
# build-any.sh <https://github.com/owner/repo>: find project + app scheme of the default branch, then build-app.sh -> out/any.ipa
set -euo pipefail
url=$1
[[ "$url" =~ ^(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(/tree/([A-Za-z0-9_./-]+))?$ ]] || { echo "bad repo url"; exit 1; }
url=${BASH_REMATCH[1]} ref=${BASH_REMATCH[3]}  # optional /tree/<tag or branch>
root=$(cd "$(dirname "$0")/.." && pwd)
probe="$root/build/probe"
git clone -q --depth 1 ${ref:+--branch "$ref"} "$url" "$probe"
cd "$probe"
sha=$(git rev-parse HEAD)
bash "$root/scripts/prepare-project.sh"
# shallowest workspace (not the one inside an .xcodeproj, not Pods), else shallowest project
proj=$(find . -name '*.xcworkspace' -not -path '*.xcodeproj/*' -not -path './Pods/*' -not -path '*/.swiftpm/*' | awk -F/ '{print NF, $0}' | sort -n | head -n 1 | cut -d' ' -f2-)
[ -n "$proj" ] || proj=$(find . -name '*.xcodeproj' -not -path './Pods/*' | awk -F/ '{print NF, $0}' | sort -n | head -n 1 | cut -d' ' -f2-)
[ -n "$proj" ] || { echo "kein Xcode-Projekt gefunden"; exit 1; }
kind=-project; [[ "$proj" == *.xcworkspace ]] && kind=-workspace
base=$(basename "$proj"); base=${base%.*}
schemes=$(xcodebuild $kind "$proj" -list -json 2>/dev/null | python3 -c 'import json,sys; j=json.load(sys.stdin); print("\n".join((j.get("workspace") or j.get("project"))["schemes"]))')
scheme=$(echo "$schemes" | grep -x "$base" || echo "$schemes" | grep -viE 'test|widget|extension|intent|watch|share|notification|framework|kit$|core' | head -n 1)
[ -n "$scheme" ] || scheme=$(echo "$schemes" | head -n 1)
echo "project=$proj scheme=$scheme sha=$sha"
bash "$root/scripts/build-app.sh" any "$url" "$sha" "${proj#./}" "$scheme"
