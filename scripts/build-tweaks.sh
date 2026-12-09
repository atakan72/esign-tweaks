#!/bin/bash
# Builds every tweaks/<id>/Tweak.m into out/<id>.dylib (arm64, iOS 14+). Runs on a macOS runner with Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CC=(xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=14.0 -dynamiclib -O2 -fobjc-arc)
FW=(-framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Security)
mkdir -p out vendor
[ -d vendor/fishhook ] || git clone --depth 1 https://github.com/facebook/fishhook vendor/fishhook
[ -d vendor/FLEX ] || git clone --depth 1 https://github.com/FLEXTool/FLEX vendor/FLEX

for dir in tweaks/*/; do
  id=$(basename "$dir")
  [ "$id" = flex ] && continue
  extra=()
  [ "$id" = sideloadfix ] && extra=(-Ivendor/fishhook vendor/fishhook/fishhook.c)
  echo "== $id"
  "${CC[@]}" "${FW[@]}" -install_name "@executable_path/$id.dylib" -o "out/$id.dylib" "$dir/Tweak.m" "${extra[@]}"
done

echo "== flex"
INC=()
while IFS= read -r d; do INC+=("-I$d"); done < <(find vendor/FLEX/Classes -type d)
SRC=()
while IFS= read -r f; do SRC+=("$f"); done < <(find vendor/FLEX/Classes -name '*.m' -o -name '*.mm' -o -name '*.c')
"${CC[@]}" -fmodules -fcxx-modules -w "${INC[@]}" "${FW[@]}" -framework WebKit -framework ImageIO \
  -framework SystemConfiguration -framework CoreData -framework UserNotifications -lsqlite3 -lz -lc++ \
  -install_name "@executable_path/flex.dylib" -o out/flex.dylib tweaks/flex/Tweak.m "${SRC[@]}"

for f in out/*.dylib; do file "$f"; done
