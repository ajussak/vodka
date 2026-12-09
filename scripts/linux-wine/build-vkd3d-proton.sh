#!/usr/bin/env bash
# Builds VKD3D-Proton (Direct3D 12 on Vulkan, LGPL-2.1-or-later) at a pinned commit and puts its 64-bit d3d12.dll and
# d3d12core.dll into a Wine build made by build-wine.sh, where a Proton keeps them and scripts/play-linux.sh
# takes them from (files/lib/wine/vkd3d-proton/x86_64-windows):
#
#   scripts/linux-wine/build-vkd3d-proton.sh ~/.local/share/vodka/wine-builds/wine-11.23-vanilla
#
# Built from source because the newest release, 3.1, carries a dxil-spirv whose old structurizer writes SPIR-V that
# NVIDIA's driver dies on for some of the title's compute programs. The commit pinned here, 55efc53 (2026-12-02), is
# the first with PIPELINE_LIBRARY_APP_CACHE_ONLY, which scripts/play-linux.sh turns on (VKD3D_SHADER_CACHE_PATH=0)
# so that vodka's pipeline blobs hold compiled pipelines; run on an RTX 3060 Ti: every program valid, the world drawn.
# VKD3D_PROTON_COMMIT names another.
#
# Needs MinGW-w64 with C++ (mingw64-gcc-c++), Meson, glslang, and Wine's widl: the one build-wine.sh compiled
# ($WORK/$TAG/build/tools/widl), else MinGW's x86_64-w64-mingw32-widl.
set -euo pipefail

COMMIT=${VKD3D_PROTON_COMMIT:-55efc5324aec1c94387540d77df352a4f0435be3}
URL=https://github.com/HansKristian-Work/vkd3d-proton.git
TAG=${TAG:-wine-11.23}
WORK=${WORK:-$HOME/.cache/vodka-wine}
SRC=$WORK/vkd3d-proton/src
BUILD=$WORK/vkd3d-proton/build-${COMMIT:0:12}
STAGE=$WORK/vkd3d-proton/install-${COMMIT:0:12}

[ $# -eq 1 ] || { echo "usage: $0 <the folder build-wine.sh installed Wine into>"; exit 2; }
OUT=$(realpath -e -- "$1")
DEST=$OUT/files/lib/wine/vkd3d-proton
[ -d "$OUT/files/lib/wine" ] || { echo "$OUT has no files/lib/wine: give the folder build-wine.sh installed Wine into"; exit 1; }

for tool in x86_64-w64-mingw32-gcc x86_64-w64-mingw32-g++ meson ninja; do
    command -v "$tool" >/dev/null || { echo "no $tool (sudo dnf install meson glslang mingw64-gcc-c++)"; exit 1; }
done
command -v glslangValidator >/dev/null || command -v glslang >/dev/null || { echo "no glslang (sudo dnf install glslang)"; exit 1; }
# VKD3D-Proton runs threads through winpthreads: a MinGW built for Win32 threads cannot build it.
x86_64-w64-mingw32-gcc -v 2>&1 | grep -q 'Thread model: posix' || {
    echo "x86_64-w64-mingw32-gcc does not use POSIX threads (Thread model: posix), which VKD3D-Proton needs"
    exit 1
}
if [ -x "$WORK/$TAG/build/tools/widl/widl" ]; then
    export PATH="$WORK/$TAG/build/tools/widl:$PATH"
elif ! command -v x86_64-w64-mingw32-widl >/dev/null; then
    echo "no widl: run build-wine.sh first (its build has tools/widl), or install mingw64-tools"
    exit 1
fi

# The source at the commit, with its submodules (dxil-spirv, the Khronos headers) at the commits it names.
mkdir -p "$WORK/vkd3d-proton"
[ -d "$SRC/.git" ] || git clone --quiet "$URL" "$SRC"
if [ "$(git -C "$SRC" rev-parse HEAD)" != "$COMMIT" ]; then
    git -C "$SRC" fetch --quiet origin
    git -C "$SRC" checkout --quiet --detach "$COMMIT"
fi
git -C "$SRC" submodule update --quiet --init --recursive
[ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ] || { echo "$SRC is not at $COMMIT"; exit 1; }

if [ ! -f "$BUILD/build.ninja" ]; then
    meson setup --cross-file "$SRC/build-win64.txt" --buildtype release --prefix "$STAGE" "$BUILD" "$SRC" \
        > "$WORK/vkd3d-proton/meson.log" 2>&1 || { tail -n 20 "$WORK/vkd3d-proton/meson.log"; exit 1; }
fi
ninja -C "$BUILD" install > "$WORK/vkd3d-proton/ninja.log" 2>&1 || { tail -n 30 "$WORK/vkd3d-proton/ninja.log"; exit 1; }

mkdir -p "$DEST/x86_64-windows"
for dll in d3d12.dll d3d12core.dll; do
    built=$(find "$STAGE" -name "$dll" -print -quit)
    [ -n "$built" ] && [ "$(head -c 2 "$built")" = MZ ] || { echo "no Windows $dll under $STAGE"; exit 1; }
    install -m 644 "$built" "$DEST/x86_64-windows/$dll.part"
    mv "$DEST/x86_64-windows/$dll.part" "$DEST/x86_64-windows/$dll"
done
cp "$SRC/LICENSE" "$SRC/COPYING" "$DEST/"
printf 'VKD3D-Proton %s, d3d12.dll and d3d12core.dll built from\n%s at commit %s\nby scripts/linux-wine/build-vkd3d-proton.sh (meson --cross-file build-win64.txt --buildtype release).\nLicensed under the GNU Lesser General Public License 2.1 or later (LICENSE, COPYING).\n' \
    "$(git -C "$SRC" describe --tags --always)" "$URL" "$COMMIT" > "$DEST/SOURCE.txt"
echo "done: $DEST/x86_64-windows (VKD3D-Proton ${COMMIT:0:12})"
