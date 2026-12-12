#!/bin/bash
# The phone practice tests: the shipped session, tap/drag mapping, and in-process Stockfish.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_host.py "the iOS playable tests" || exit 1
bash Tools/build-phone-stockfish.sh macos
root=$PWD
lib="$root/build/phone-stockfish/lib"
cd platforms/ios
swift test --filter PhonePlayableTests --disable-sandbox \
  --build-path "$root/build/phone-playable-tests" \
  -Xlinker -L -Xlinker "$lib" \
  -Xlinker -lphone_stockfish \
  -Xlinker -lc++
