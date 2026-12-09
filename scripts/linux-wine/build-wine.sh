#!/usr/bin/env bash
# Builds an official WineHQ release for vodka (larp's runtime), 64-bit only, and installs it in the layout of a
# Proton build, so that scripts/play-linux.sh takes it as it takes a Proton:
#
#   scripts/linux-wine/build-wine.sh [vanilla | vodka]
#   scripts/play-linux.sh --wine ~/.local/share/vodka/wine-builds/wine-11.23-vodka <exe>
#
# vanilla: the release as WineHQ tagged it ($TAG, wine-11.23 by default), the control of every measurement.
# vodka: the same release with the patches named in scripts/linux-wine/$TAG/series, in that order.
# Both come from one source tree and one build tree in $WORK (~/.cache/vodka-wine/$TAG). Each run first puts the
# source back to the tag, then applies the variant's patches, so a change of variant rebuilds only what the patches
# touch, with the same compiler and settings: the two installations differ in the patches and in nothing else.
# The installation goes in $LARP_WINE_BUILDS/$TAG-<variant> (~/.local/share/vodka/wine-builds); VKD3D-Proton
# (build-vkd3d-proton.sh) and DXVK's dxgi with dxvk-nvapi (fetch_dxgi_nvapi.py) are put into the same folder and kept
# when Wine is installed again.
#
# 64-bit only (--enable-archs=x86_64): the runtime and the title are 64-bit and the launcher makes a win64 prefix.
# Needs what Fedora's wine package is built with (sudo dnf builddep wine): MinGW-w64 for the Windows side, and X11,
# Vulkan, PulseAudio, SDL2 and udev, which configure is told to require (a build without sound or pads is refused).
# It can run in a toolbox, the result on the system (README.md, "WineHQ's own release, built here").
set -euo pipefail

VARIANT=${1:-vanilla}
case $VARIANT in
    vanilla | vodka) ;;
    *) echo "usage: $0 [vanilla | vodka]"; exit 2 ;;
esac
TAG=${TAG:-wine-11.23}
URL=https://gitlab.winehq.org/wine/wine.git
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/.cache/vodka-wine}/$TAG
SRC=$WORK/src
BUILD=$WORK/build
BUILDS=${LARP_WINE_BUILDS:-$HOME/.local/share/vodka/wine-builds}
OUT=${OUT:-$BUILDS/$TAG-$VARIANT}
SERIES=$HERE/$TAG/series

command -v x86_64-w64-mingw32-gcc >/dev/null || {
    echo "no MinGW-w64 compiler (x86_64-w64-mingw32-gcc): sudo dnf builddep wine"
    exit 1
}

# The installation goes in a folder of its own: never into the work tree or this repository, and never over a folder
# this script did not make (it holds BUILD.txt).
OUT=$(realpath -m -- "$OUT")
for inside in "$(realpath -m -- "$WORK")" "$(realpath -m -- "$HERE/../..")"; do
    case "${OUT%/}/" in
        "${inside%/}/"*) echo "OUT ($OUT) is inside $inside; choose another folder"; exit 1 ;;
    esac
done
if [ -e "$OUT" ] && [ ! -f "$OUT/BUILD.txt" ]; then
    echo "$OUT exists and was not made by this script (no BUILD.txt); remove it or set OUT elsewhere"
    exit 1
fi

# The patches of the variant, all checked before any is applied.
patches=()
if [ "$VARIANT" = vodka ]; then
    [ -f "$SERIES" ] || { echo "no $SERIES: the vodka variant has no patches for $TAG"; exit 1; }
    while read -r name; do
        case $name in '' | '#'*) continue ;; esac
        [ -f "$HERE/$TAG/$name" ] || { echo "$SERIES names $name, which is not in $HERE/$TAG"; exit 1; }
        patches+=("$HERE/$TAG/$name")
    done < "$SERIES"
    [ ${#patches[@]} -gt 0 ] || { echo "$SERIES names no patch"; exit 1; }
fi

# The source: the tag, shallow, kept between runs.
mkdir -p "$WORK"
if [ ! -d "$SRC/.git" ]; then
    git clone --quiet --depth 1 --branch "$TAG" "$URL" "$SRC"
fi
[ "$(git -C "$SRC" describe --tags --exact-match 2>/dev/null)" = "$TAG" ] || {
    echo "$SRC is not at $TAG; remove it to clone again"
    exit 1
}
# Back to the tag exactly. git rewrites only the files that differ, so make rebuilds only what the last variant's
# patches had touched.
git -C "$SRC" reset --quiet --hard
git -C "$SRC" clean --quiet -fd
for p in "${patches[@]}"; do
    git -C "$SRC" apply --check "$p" || { echo "$(basename "$p") does not apply to $TAG"; exit 1; }
    git -C "$SRC" apply "$p"
    echo "applied $(basename "$p")"
done

# Configured again only when its options change. The prefix is /files, installed under DESTDIR=$OUT: Wine finds its
# libraries from where its loader is, so <OUT>/files/bin/wine runs from anywhere, as a Proton's does. --libdir keeps
# lib (Fedora's config.site would make it lib64). WINE_TESTS=1 builds Wine's own tests too, to run them against a
# variant (dlls/ntdll/tests, dlls/kernel32/tests in $BUILD).
config=(--enable-archs=x86_64 --prefix=/files --libdir=/files/lib --with-x --with-vulkan --with-pulse --with-sdl
        --with-udev)
[ "${WINE_TESTS:-0}" = 1 ] || config+=(--disable-tests)
mkdir -p "$BUILD"
if [ ! -f "$BUILD/Makefile" ] || [ "$(cat "$BUILD/vodka-configure" 2>/dev/null)" != "${config[*]}" ]; then
    (cd "$BUILD" && "$SRC/configure" "${config[@]}" > "$WORK/configure.log" 2>&1) || {
        tail -n 20 "$WORK/configure.log"
        echo "configure failed: $WORK/configure.log"
        rm -f "$BUILD/Makefile"
        exit 1
    }
    echo "${config[*]}" > "$BUILD/vodka-configure"
fi
make -C "$BUILD" -j"$(nproc)" > "$WORK/make-$VARIANT.log" 2>&1 || {
    tail -n 30 "$WORK/make-$VARIANT.log"
    echo "make failed: $WORK/make-$VARIANT.log"
    exit 1
}
make -C "$BUILD" install DESTDIR="$OUT" > "$WORK/install-$VARIANT.log" 2>&1 || {
    tail -n 20 "$WORK/install-$VARIANT.log"
    echo "make install failed: $WORK/install-$VARIANT.log"
    exit 1
}

{
    echo "$TAG ($VARIANT), WineHQ commit $(git -C "$SRC" rev-parse HEAD)"
    echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ) on $(uname -r) by scripts/linux-wine/build-wine.sh"
    echo "gcc: $(gcc -dumpfullversion), mingw: $(x86_64-w64-mingw32-gcc -dumpfullversion)"
    for p in "${patches[@]}"; do echo "patch: $(basename "$p") $(sha256sum "$p" | cut -d' ' -f1)"; done
} > "$OUT/BUILD.txt"
echo "done: $OUT ($("$OUT/files/bin/wine" --version))"
echo "next: scripts/linux-wine/build-vkd3d-proton.sh $OUT; python -I scripts/linux-wine/fetch_dxgi_nvapi.py $OUT"
