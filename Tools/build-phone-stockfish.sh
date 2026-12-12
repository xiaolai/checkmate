#!/bin/bash
# Build the in-process Stockfish archive for the phone engine. The official source archive stays unmodified.
# Usage: Tools/build-phone-stockfish.sh macos|ios-simulator
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_host.py "the phone Stockfish build" || exit 1
slice=${1:?usage: Tools/build-phone-stockfish.sh macos|ios-simulator}
case "$slice" in
  macos|ios-simulator) ;;
  *) echo "unknown slice: $slice" >&2; exit 1 ;;
esac
resources="$PWD/Sources/CheckmateCore/Resources"
archive="$PWD/ThirdParty/Stockfish/sf_19-source.tar.gz"
python3 - "$archive" "$resources/stockfish-build.json" <<'PY'
import hashlib, json, pathlib, sys
assert hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest() == json.load(open(sys.argv[2]))["sourceSHA256"]
PY
work="$PWD/build/phone-stockfish/$slice"
rm -rf "$work"
mkdir -p "$work" "$PWD/build/phone-stockfish/lib"
tar -xzf "$archive" -C "$work"
src="$work/Stockfish-sf_19/src"
cp "$resources/nn-1a298aa575a0.nnue" "$src/"
cp Tools/phone-stockfish/phone_stockfish.cpp Tools/phone-stockfish/phone_stockfish.h "$src/"
jobs=$(sysctl -n hw.ncpu)
objects=(
  attacks.o benchmark.o bitboard.o evaluate.o misc.o movegen.o movepick.o position.o
  search.o thread.o timeman.o tt.o uci.o ucioption.o tune.o tbprobe.o
  nnue_accumulator.o nnue_misc.o network.o half_ka_v2_hm.o full_threats.o pp_3wide.o
  engine.o score.o memory.o phone_stockfish.o
)
make_flags=(ARCH=apple-silicon COMP=clang optimize=no)
if [[ "$slice" == ios-simulator ]]; then
  sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
  make_flags+=(mac_target_flags="-target arm64-apple-ios17.0-simulator -isysroot ${sdk} -miphoneos-version-min=17.0")
fi
(
  cd "$src"
  if [[ "$slice" == ios-simulator ]]; then
    recipe=$(CXXFLAGS="-DNNUE_EMBEDDING_OFF -O2" make -n -j1 "${make_flags[@]}" attacks.o)
    echo "$recipe" | grep -q 'apple-ios'
    if echo "$recipe" | grep -q mmacosx-version-min; then
      echo "iOS objects still target macOS" >&2
      exit 1
    fi
  fi
  CXXFLAGS="-DNNUE_EMBEDDING_OFF -O2" make -j"$jobs" "${make_flags[@]}" "${objects[@]}"
  rm -f main.o
  ar rcs libphone_stockfish.a "${objects[@]}"
)
cp "$src/libphone_stockfish.a" "$PWD/build/phone-stockfish/lib/libphone_stockfish.a"
echo "phone stockfish archive ($slice) -> build/phone-stockfish/lib/libphone_stockfish.a"
