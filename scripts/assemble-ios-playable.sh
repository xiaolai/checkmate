#!/bin/bash
# Clean iOS Simulator build of the phone practice app, then an .app with the GPL notices and no Mac engine binary.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_host.py "the iOS playable build" || exit 1
echo "destination: generic/platform=iOS Simulator,OS=17.0,name=iPhone"
echo "swift destination triple: arm64-apple-ios17.0-simulator"
bash Tools/build-phone-stockfish.sh ios-simulator
root=$PWD
lib="$root/build/phone-stockfish/lib"
build="$root/build/ios-playable"
rm -rf "$build"
cd platforms/ios
swift build --triple arm64-apple-ios17.0-simulator --product CheckmatePhone --disable-sandbox \
  --build-path "$build" \
  -Xlinker -L -Xlinker "$lib" \
  -Xlinker -lphone_stockfish \
  -Xlinker -lc++
binary=$(find "$build" -type f -name CheckmatePhone ! -path '*.dSYM/*' -print -quit)
[[ -n "$binary" && -f "$binary" ]] || { echo "iOS binary missing under $build" >&2; exit 1; }
kind=$(file -b "$binary")
[[ "$kind" == *arm64* ]] || { echo "iOS binary is not arm64: $kind" >&2; exit 1; }
app="$root/build/CheckmatePhone.app"
rm -rf "$app"
mkdir -p "$app"
cp "$root/platforms/ios/Support/Info.plist" "$app/Info.plist"
cp "$binary" "$app/CheckmatePhone"
cp "$root/platforms/ios/Support/StoreListing.txt" "$app/StoreListing.txt"
cp "$root/Sources/CheckmateCore/Resources/Stockfish-COPYING.txt" "$app/Stockfish-COPYING.txt"
cp "$root/Sources/CheckmateCore/Resources/stockfish-build.json" "$app/stockfish-build.json"
# Resource bundles the shared modules need (chess.js). The Mac Stockfish executable is not part of this app.
while IFS= read -r bundle; do
  name=$(basename "$bundle")
  rm -rf "$app/$name"
  cp -R "$bundle" "$app/$name"
done < <(find "$build" -type d -name '*.bundle')
while IFS= read -r -d '' engine; do
  kind=$(file -b "$engine")
  [[ "$kind" == *Mach-O* ]] && rm -f "$engine"
done < <(find "$app" -type f -name stockfish -print0)
leftover=$(find "$app" -type f -name stockfish -print -quit)
if [[ -n "$leftover" ]]; then
  echo "Mac Stockfish executable is still in the app" >&2
  exit 1
fi
grep -q "GPL-3.0-or-later" "$app/StoreListing.txt"
[[ -f "$app/Stockfish-COPYING.txt" && -f "$app/stockfish-build.json" ]]
nm "$app/CheckmatePhone" | grep phone_stockfish_start >/dev/null
while IFS= read -r bundle; do codesign --force --sign - "$bundle" >/dev/null; done < <(find "$app" -type d -name '*.bundle')
codesign --force --sign - "$app" >/dev/null
echo "product: $app"
echo "binary: $(file "$app/CheckmatePhone")"
find "$app" -type f | sort
