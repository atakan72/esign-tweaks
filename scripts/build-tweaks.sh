#!/bin/bash
# Builds every tweaks/<id>/Tweak.m into out/<id>.dylib (arm64, iOS 14+). Runs on a macOS runner with Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CC=(xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=14.0 -dynamiclib -O2 -fobjc-arc)
FW=(-framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Security -framework AVFoundation -framework CoreLocation -framework LocalAuthentication)
mkdir -p out vendor
# pinned, reviewed upstream commits: these end up inside injected dylibs
fetch() { [ -d "vendor/$1" ] || { git init -q "vendor/$1" && git -C "vendor/$1" fetch -q --depth 1 "$2" "$3" && git -C "vendor/$1" checkout -q FETCH_HEAD; }
          [ "$(git -C "vendor/$1" rev-parse HEAD)" = "$3" ] || { echo "vendor/$1 not at $3"; exit 1; }; }
fetch fishhook https://github.com/facebook/fishhook aadc161ac3b80db07a9908851839a17ba63a9eb1
fetch FLEX https://github.com/FLEXTool/FLEX dac6130e0c7aca0bbf7ff8c0b57ba284776bfdff

for dir in tweaks/*/; do
  id=$(basename "$dir")
  [ "$id" = flex ] && continue
  extra=()
  { [ "$id" = sideloadfix ] || [ "$id" = keychainfix ]; } && extra=(-Ivendor/fishhook vendor/fishhook/fishhook.c)
  echo "== $id"
  "${CC[@]}" "${FW[@]}" -install_name "@executable_path/$id.dylib" -o "out/$id.dylib" "$dir/Tweak.m" ${extra[@]+"${extra[@]}"}  # bash 3.2: empty array + set -u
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
