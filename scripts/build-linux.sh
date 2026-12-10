#!/bin/sh
# Builds vodka.exe on Linux for x86_64-pc-windows-msvc with cargo-xwin, as mandy builds leonida.exe
# (~/Code/GTA/mandy/docs/linux_d3d12.md, "Building it"):
#
#   scripts/build-linux.sh [extra cargo arguments, e.g. --features diagnostics]
#
# The result is target/x86_64-pc-windows-msvc/release/vodka.exe; apps/larp/build.rs compiles the replacement shaders
# into target/shader-replace, where vodka.exe finds them (..\..\shader-replace from its folder).
#
# dxc: DXC from the environment, else LARP_DXC in the profile (~/.config/vodka/play-linux.env), else
# ~/.local/share/dxc/bin/dxc (Microsoft's linux_dxc release unpacked there), else dxc on PATH.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(dirname "$here")
profile=${LARP_PLAY_PROFILE:-${XDG_CONFIG_HOME:-$HOME/.config}/vodka/play-linux.env}

profile_value() {  # profile_value NAME: the value of NAME= in the profile, ~/ expanded; empty when absent
    [ -f "$profile" ] || return 0
    sed -n "s/^$1=//p" "$profile" | tail -n 1 | sed "s|^~/|$HOME/|"
}

if [ -z "${DXC:-}" ]; then
    DXC=$(profile_value LARP_DXC)
    [ -n "$DXC" ] || { [ -x "$HOME/.local/share/dxc/bin/dxc" ] && DXC=$HOME/.local/share/dxc/bin/dxc; } || true
    [ -n "$DXC" ] || DXC=$(command -v dxc 2>/dev/null || true)
fi
if [ -z "$DXC" ] || [ ! -x "$DXC" ]; then
    echo "build-linux: no dxc. Unpack Microsoft's linux_dxc_*.tar.gz (github.com/microsoft/DirectXShaderCompiler," >&2
    echo "  releases) into ~/.local/share/dxc, or name it with LARP_DXC= in $profile." >&2
    exit 1
fi
export DXC
# Linux dxc loads libdxcompiler.so and libdxil.so (the validator, which signs the shaders) from ../lib.
export LD_LIBRARY_PATH="$(dirname "$(dirname "$DXC")")/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# rustup's cargo, not the distribution's (/usr/bin/cargo has no Windows standard library).
export PATH=$HOME/.cargo/bin:$PATH
# cargo-xwin's cached clang-cl link goes stale when the distribution replaces clang (mandy's linux_d3d12.md).
link=${XDG_CACHE_HOME:-$HOME/.cache}/cargo-xwin/clang-cl
if [ -L "$link" ] && [ ! -e "$link" ]; then rm -f "$link"; fi
# Windows headers are case-insensitive, the xwin SDK splat on Linux is not: alias the spellings vendored code uses
# (third-party/opus-1.5.2/silk/x86/NSQ_del_dec_avx2.c includes <Intsafe.h>, the SDK ships intsafe.h).
shared=${XDG_CACHE_HOME:-$HOME/.cache}/cargo-xwin/xwin/sdk/include/shared
if [ -f "$shared/intsafe.h" ] && [ ! -e "$shared/Intsafe.h" ]; then ln -s intsafe.h "$shared/Intsafe.h"; fi

toolchain=$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$repo/rust-toolchain.toml")
cd "$repo"
echo "build-linux: rust $toolchain, dxc $DXC"
exec rustup run "$toolchain" cargo xwin build --locked --release --target x86_64-pc-windows-msvc -p larp "$@"
