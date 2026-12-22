#!/usr/bin/env bash
# Builds build/ears/libchefears.a: Ears/ears.cpp together with llama.cpp (MIT), which runs the Egyptian speech model
# (QwenCleo-ASR) on the Mac's graphics chip. One static file, so the app stays one signed program.
# Needs Xcode's tools and the internet once; CMake is fetched when it isn't there. Without this file the app still
# builds, and listens with Apple's speech recognition only.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LLAMA=b13636
LLAMA_SHA=7a5f9e2874bec9f21715406c3d04a04d861fd4cd14f9281c8f88d6e08441fbd3
CMAKE=3.31.6
CMAKE_SHA=330b9514f5112e5ed4fb08b8b05803b776fd9b539a6ae12927d14dcc0ee2ba8d
CACHE="${CHEF_EARS_CACHE:-$ROOT/build/cache/ears}"
OUT="$ROOT/build/ears"

stamp="$LLAMA $(cat "$ROOT/Ears/ears.cpp" "$ROOT/Ears/include/CEars.h" "${BASH_SOURCE[0]}" | shasum -a 256 | cut -d' ' -f1)"
if [[ -f "$OUT/libchefears.a" && "$(cat "$OUT/stamp" 2>/dev/null)" == "$stamp" ]]; then echo "==> The Egyptian speech model's runtime is built"; exit 0; fi

# get <url> <sha256> <folder>
get() {
    [[ -f "$3/.complete" ]] && return
    rm -rf "$3"; mkdir -p "$3"
    curl -fsSL --retry 5 -o "$3.tgz" "$1"
    echo "$2  $3.tgz" | shasum -a 256 -c - >/dev/null || { echo "error: $1 is not the file it was" >&2; exit 1; }
    tar -xzf "$3.tgz" -C "$3" --strip-components 1
    rm "$3.tgz"; touch "$3/.complete"
}

mkdir -p "$CACHE" "$OUT"
echo "==> Building the Egyptian speech model's runtime (llama.cpp $LLAMA)"
get "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$LLAMA.tar.gz" "$LLAMA_SHA" "$CACHE/llama-$LLAMA"
cmake="$(command -v cmake || true)"
if [[ -z "$cmake" ]]; then
    get "https://github.com/Kitware/CMake/releases/download/v$CMAKE/cmake-$CMAKE-macos-universal.tar.gz" "$CMAKE_SHA" "$CACHE/cmake-$CMAKE"
    cmake="$CACHE/cmake-$CMAKE/CMake.app/Contents/bin/cmake"
fi

"$cmake" -S "$CACHE/llama-$LLAMA" -B "$CACHE/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
    -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_MTMD=ON -DMTMD_VIDEO=OFF > "$CACHE/build.log" 2>&1 \
  && nice -n 10 "$cmake" --build "$CACHE/build" --target mtmd llama ggml -j "$(sysctl -n hw.perflevel0.physicalcpu)" >> "$CACHE/build.log" 2>&1 \
  || { tail -20 "$CACHE/build.log" >&2; exit 1; }

src="$CACHE/llama-$LLAMA"
clang++ -std=c++17 -O2 -mmacosx-version-min=14.0 -Wno-deprecated-declarations \
    -I"$src/include" -I"$src/ggml/include" -I"$src/tools/mtmd" -I"$ROOT/Ears/include" -c "$ROOT/Ears/ears.cpp" -o "$OUT/ears.o"
libs=(); while IFS= read -r lib; do libs+=("$lib"); done < <(find "$CACHE/build" -name '*.a')
libtool -static -no_warning_for_no_symbols -o "$OUT/libchefears.a" "$OUT/ears.o" "${libs[@]}"
rm "$OUT/ears.o"
echo "$stamp" > "$OUT/stamp"
echo "==> $OUT/libchefears.a"
