#!/bin/sh
# Starts vodka.exe (the Windows program scripts/build-linux.sh makes) on Linux under Wine with VKD3D-Proton: the Linux
# counterpart of docs/launchers/*.bat, ported from gimzzy-larp's linux branch, itself built on mandy's
# scripts/play-linux.sh and the same Wine, VKD3D-Proton, DXVK dxgi and dxvk-nvapi.
#
#   scripts/play-linux.sh [--standalone] [--wine DIR] [--series-s] [--intro] [--resolution RES] [--no-dlss] [--dry-run]
#                         [game exe]
#
# --standalone: the game alone, without GNOME: gamescope on the card and PipeWire (scripts/session-linux.sh), from a
# text console (Ctrl+Alt+F3). The same mode from GDM's session menu: see scripts/session-linux.sh.
#
# The profile ~/.config/vodka/play-linux.env (LARP_PLAY_PROFILE names another) holds what belongs to this
# machine, as lines NAME=value read and never run; the environment wins over it:
#   LARP_GAME_EXE   the title's game_scarlett_master.exe (when none is given on the command line)
#   LARP_PROTON     the Wine folder (holding files/bin/wine); else vodka's own build,
#                   ~/.local/share/vodka/wine-builds/wine-11.23-vodka (scripts/linux-wine/README.md)
#   LARP_VKD3D      the folder with VKD3D-Proton's d3d12.dll and d3d12core.dll; else the
#                   Wine folder's lib/wine/vkd3d-proton
#   LARP_CONSOLE    series-x (the default) or series-s; --series-s on the command line wins
#   LARP_CARD_BUDGET  MB of the card's memory larp goes by (--card-budget), below what Wine reports: the desktop
#                   holds part of the card (about 0.9 GB here). mandy runs an 8 GB RTX 3060 Ti at 6400.
#   LARP_STREAM_BUDGET  the game's streamed-memory budget (default or MB, --stream-budget), gimzzy's options.ini
#                   stream_budget (scripts/session-linux.sh sets it for the standalone session)
#   LARP_FRAME_RATE 30, 40 or 60 (default 60), gimzzy's options.ini frame_rate
#   LARP_FSR_PATH   the folder with amd_fidelityfx_loader_dx12.dll, as a DOS path (Z:\...): passed as it is
#   LARP_DLSS_PATH  the folder with nvngx_dlss.dll (Unix path); else mandy's d3d12/nvidia-sdk/DLSS
#   any LARP_*, VKD3D_*, DXVK_*, __GL_* setting of the runtime or the libraries
#
# The card's limits under Wine and VKD3D-Proton: ~/Code/GTA/gimzzy-larp-linux/docs/linux-gpu.md (gimzzy's own fixes there
# are not in homie's code).
# Everything larp writes goes under ~/.local/share/vodka: its own Wine prefix, cache/, data/ (saves), logs/.
set -eu

usage() {
    echo "usage: $0 [--standalone] [--wine DIR] [--series-s] [--intro] [--resolution RES] [--no-dlss] [--dry-run] [game exe]" >&2
    exit 2
}

wine_dir=
dry=0
console=
intro=0
resolution=
dlss=1
if [ "${1:-}" = --standalone ]; then
    shift
    exec "$(cd "$(dirname "$0")" && pwd)/session-linux.sh" "$@"
fi
while [ $# -gt 0 ]; do
    case $1 in
        --standalone) echo "$0: --standalone comes first" >&2; exit 2 ;;
        --wine) [ $# -ge 2 ] || usage; shift; wine_dir=$1 ;;
        --series-s) console=series-s ;;
        --intro) intro=1 ;;
        --resolution) [ $# -ge 2 ] || usage; shift; resolution=$1 ;;
        --no-dlss) dlss=0 ;;
        --dry-run) dry=1 ;;
        -h | --help) usage ;;
        --*) usage ;;
        *) break ;;
    esac
    shift
done
[ $# -le 1 ] || usage

here=$(cd "$(dirname "$0")" && pwd)
repo=$(dirname "$here")
data=${XDG_DATA_HOME:-$HOME/.local/share}/vodka
config=${XDG_CONFIG_HOME:-$HOME/.config}

# --- The profiles: NAME=value, # comments, ~/ at the start of a value is the home folder; read, never run.
read_profile() {  # read_profile FILE [NAME...]: exports each line's NAME not set already (only the NAMEs listed, if any)
    file=$1
    shift
    [ -f "$file" ] || return 0
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        case $line in '#'* | '') continue ;; *[!\ \	]*) ;; *) continue ;; esac
        case $line in *=*) ;; *) echo "play-linux: $file, line $n: not NAME=value: $line" >&2; exit 2 ;; esac
        name=${line%%=*}
        case $name in
            '' | [!A-Z_]* | *[!A-Z0-9_]*) echo "play-linux: $file, line $n: not NAME=value: $line" >&2; exit 2 ;;
        esac
        if [ $# -gt 0 ]; then
            case " $* " in *" $name "*) ;; *) continue ;; esac
        fi
        value=${line#*=}
        case $value in '~/'*) value=$HOME/${value#'~/'} ;; esac
        eval "already=\${$name+set}"  # $name is [A-Z_][A-Z0-9_]*, checked above
        [ -n "$already" ] || export "$name=$value"
    done < "$file"
}
profile=${LARP_PLAY_PROFILE:-$config/vodka/play-linux.env}
read_profile "$profile"

case ${console:-${LARP_CONSOLE:-}} in
    '' | series-x) console= ;;
    series-s) console=series-s ;;
    *) echo "play-linux: LARP_CONSOLE is series-x or series-s" >&2; exit 2 ;;
esac

set_default() { eval "[ -n \"\${$1:-}\" ] || export $1=\"\$2\""; }
winpath() { printf 'Z:%s' "$1" | tr / '\\'; }

game_exe=${1:-${LARP_GAME_EXE:-}}
[ -n "$game_exe" ] || { echo "play-linux: no game: give game_scarlett_master.exe, or LARP_GAME_EXE= in $profile" >&2; exit 2; }
[ -f "$game_exe" ] || { echo "play-linux: no $game_exe" >&2; exit 1; }
game_exe=$(cd "$(dirname "$game_exe")" && pwd)/$(basename "$game_exe")

# --- The Wine: --wine, else LARP_PROTON, else vodka's own build (scripts/linux-wine: WineHQ 11.23 with the patches of
# scripts/linux-wine/wine-11.23/series, VKD3D-Proton 55efc53, DXVK's dxgi and dxvk-nvapi). Run by its path, so its own
# wineserver starts.
wine_dir=${wine_dir:-${LARP_PROTON:-${LARP_WINE_BUILDS:-${XDG_DATA_HOME:-$HOME/.local/share}/vodka/wine-builds}/wine-11.23-vodka}}
files=$wine_dir/files
[ -x "$files/bin/wine" ] || {
    echo "play-linux: $wine_dir has no files/bin/wine. Build vodka's Wine (scripts/linux-wine/README.md):" >&2
    echo "  scripts/linux-wine/build-wine.sh vodka && scripts/linux-wine/build-vkd3d-proton.sh $wine_dir" >&2
    echo "  python -I scripts/linux-wine/fetch_dxgi_nvapi.py $wine_dir" >&2
    echo "or name another with --wine DIR or LARP_PROTON= in $profile" >&2
    exit 1
}
wine=$files/bin/wine
wineserver=$files/bin/wineserver
export WINEPREFIX=${LARP_WINEPREFIX:-$data/prefix-$(basename "$wine_dir")}
export WINEARCH=win64
sys32=$WINEPREFIX/drive_c/windows/system32

# --- What runs in it.
runtime=${LARP_RUNTIME:-$repo/target/x86_64-pc-windows-msvc/release/vodka.exe}
[ -f "$runtime" ] || { echo "play-linux: no $runtime: scripts/build-linux.sh builds it" >&2; exit 1; }
vkd3d=${LARP_VKD3D:-$files/lib/wine/vkd3d-proton/x86_64-windows}
for dll in d3d12.dll d3d12core.dll; do
    [ -f "$vkd3d/$dll" ] || { echo "play-linux: no $vkd3d/$dll (VKD3D-Proton)" >&2; exit 1; }
done
vkd3d_source=$(head -n 1 "$vkd3d/SOURCE.txt" 2>/dev/null || echo "$vkd3d")
dxvk=$files/lib/wine/dxvk/x86_64-windows
dxvk_dlls=
for dll in dxgi d3d11 d3d10core; do
    if [ -f "$dxvk/$dll.dll" ]; then dxvk_dlls="$dxvk_dlls${dxvk_dlls:+,}$dll"; fi
done
nvapi=$files/lib/wine/nvapi/x86_64-windows
nvidia=0
if [ -e /proc/driver/nvidia/version ]; then nvidia=1; fi

# --- What gimzzy took from options.ini comes from the profile here (homie has no options.ini; the rest of its settings
# are in the game's F10 menu, kept in data/<title>/settings.ini; an environment variable wins over the menu).
set_default LARP_FRAME_RATE 60
stream_budget=${LARP_STREAM_BUDGET:-default}
case $LARP_FRAME_RATE in 30 | 40 | 60) ;; *) echo "play-linux: LARP_FRAME_RATE is 30, 40 or 60" >&2; exit 2 ;; esac
case $stream_budget in default | [1-9] | [1-9][0-9] | [1-9][0-9][0-9] | [1-9][0-9][0-9][0-9] | [1-9][0-9][0-9][0-9][0-9]) ;;
    *) echo "play-linux: LARP_STREAM_BUDGET is default or a number of MB (as 3000)" >&2; exit 2 ;;
esac

set_default LARP_CACHE_DIR "$data/cache"
set_default LARP_DATA_DIR "$data/data"
cache_unix=$LARP_CACHE_DIR
data_unix=$LARP_DATA_DIR
export LARP_CACHE_DIR="$(winpath "$cache_unix")" LARP_DATA_DIR="$(winpath "$data_unix")"
if [ -n "$resolution" ]; then export LARP_RESOLUTION="$resolution"; fi

# --- DLSS, as mandy's play-linux.sh sets it up: dxvk-nvapi through DXVK's dxgi, the driver's NGX DLLs, NGX's key.
overrides=
dlss_unix=${LARP_DLSS_PATH:-$HOME/Code/GTA/mandy/d3d12/nvidia-sdk/DLSS/lib/Windows_x86_64/rel}
case $dlss_unix in [A-Za-z]:*) dlss_unix= ;; esac  # a DOS path given already: taken as it is
if [ "$dlss" = 1 ] && [ "$nvidia" = 1 ]; then
    if [ -n "$dlss_unix" ]; then export LARP_DLSS_PATH="$(winpath "$dlss_unix")"; fi
    set_default DXVK_ENABLE_NVAPI 1
    overrides="nvapi64,nvofapi64=n"
else
    dlss=0
fi
export WINEDLLOVERRIDES="d3d12,d3d12core=n;${overrides:+$overrides;}${dxvk_dlls:+$dxvk_dlls,}d3dcompiler_47=n${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"

# --- NVIDIA's driver (mandy's play-linux.sh says why each).
nv_cache=
if [ "$nvidia" = 1 ]; then
    set_default VKD3D_CONFIG no_descriptor_heap
    set_default VKD3D_DISABLE_EXTENSIONS VK_NV_raw_access_chains
    nv_cache=${__GL_SHADER_DISK_CACHE_PATH:-$HOME/.cache/vodka-nvidia}
    set_default __GL_SHADER_DISK_CACHE_PATH "$nv_cache"
    set_default __GL_SHADER_DISK_CACHE_SIZE 21474836480
    set_default __GL_SHADER_DISK_CACHE_SKIP_CLEANUP 1
fi
# --- LARP_DIAG=fault: the crash hunt (gimzzy's docs/linux-gpu.md, "Diagnosing a crash"). VKD3D-Proton's fault report names the
# address a faulting shader read and the resource that held it (an NVIDIA Xid 13); breadcrumbs_sync, not breadcrumbs,
# or Wine ends the process before the report is written. Slower: for runs that hunt a crash, not for play. Every run
# writes a crash report when it ends badly (below); this mode makes it name the culprit.
case ${LARP_DIAG:-} in
    '') ;;
    fault)
        export VKD3D_CONFIG="${VKD3D_CONFIG:+$VKD3D_CONFIG,}breadcrumbs_sync,fault"
        set_default VKD3D_DEBUG err
        echo "larp: LARP_DIAG=fault: VKD3D_CONFIG=$VKD3D_CONFIG (slower; for hunting a crash)"
        ;;
    *) echo "larp: LARP_DIAG=$LARP_DIAG not known (fault); left off" >&2 ;;
esac
# VKD3D-Proton's own cache off (0): with it on, it enforces its global pipeline cache and the cached blobs larp keeps
# per pipeline (larp-gpu's pipeline/blobs.rs, VKD3D_CONFIG=pipeline_library_app_cache) hold no compiled pipeline, so
# tens of thousands are compiled again at every launch. 0 sets PIPELINE_LIBRARY_APP_CACHE_ONLY (vkd3d-proton 55efc53
# and later; mandy's d3d12/docs/findings.md, "The pipeline library keeps the compiled pipelines").
vkd3d_cache=
set_default VKD3D_SHADER_CACHE_PATH 0
case $VKD3D_SHADER_CACHE_PATH in 0 | *:*) ;; /*) VKD3D_SHADER_CACHE_PATH=$(winpath "$VKD3D_SHADER_CACHE_PATH") ;; esac
export VKD3D_SHADER_CACHE_PATH

# --- The command, as the launchers make it.
set -- run "$game_exe" --execute
if [ -n "$console" ]; then set -- "$@" --console "$console"; fi
if [ "$stream_budget" != default ]; then set -- "$@" --stream-budget "$stream_budget"; fi
if [ -n "${LARP_CARD_BUDGET:-}" ]; then set -- "$@" --card-budget "$LARP_CARD_BUDGET"; fi
set -- "$@" --
if [ "$intro" = 0 ]; then set -- "$@" -skipToIIS; fi

if [ "$dry" = 1 ]; then
    echo "game:     $game_exe (${console:-series-x})"
    echo "runtime:  $runtime"
    echo "wine:     $wine (prefix $WINEPREFIX)"
    echo "vkd3d:    $vkd3d_source"
    echo "dxvk:     ${dxvk_dlls:-none}; dlss: $([ "$dlss" = 1 ] && echo "on ($dlss_unix)" || echo off)"
    echo "profile:  $profile$([ -f "$profile" ] || echo ' (none)')"
    env | grep -E '^(LARP_|VKD3D_|__GL_|DXVK_|WINEDLLOVERRIDES=)' | sort
    echo "command:  $wine $runtime $*"
    exit 0
fi

if pgrep -f -- 'vodka\.exe run' >/dev/null 2>&1; then
    echo "play-linux: vodka.exe is already running; close it first." >&2
    exit 1
fi

# --- The prefix: made once (no Mono, no Gecko), then the DLLs copied in when missing or different.
mkdir -p "$cache_unix" "$data_unix"
if [ -n "$vkd3d_cache" ]; then mkdir -p "$vkd3d_cache"; fi
if [ -n "$nv_cache" ]; then mkdir -p "$nv_cache"; fi
if [ ! -d "$sys32" ]; then
    echo "larp: making its Wine prefix in $WINEPREFIX"
    mkdir -p "$WINEPREFIX"
    WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" "$wine" wineboot -u >/dev/null 2>&1
    WINEDEBUG=-all "$wineserver" -w >/dev/null 2>&1 || true
fi
copy_in() {  # copy_in <folder> <dll>...: the DLLs that differ from the prefix's
    from=$1
    shift
    for dll in "$@"; do
        cmp -s "$from/$dll" "$sys32/$dll" || cp "$from/$dll" "$sys32/$dll"
    done
}
# Pads: winebus reads them by default only through hidraw, whose nodes udev often leaves to root (a Bluetooth Xbox
# Wireless Controller through uhid shows as 0000:0000 with a root-only /dev/hidraw*). Its evdev path reads
# /dev/input/event*, which the logged-in user has: turned on (DisableInput=0), so XInput sees the pad.
if ! grep -q '"DisableInput"=dword:00000000' "$WINEPREFIX/system.reg" 2>/dev/null; then
    WINEDEBUG=-all "$wine" reg add 'HKLM\System\CurrentControlSet\Services\winebus' /v DisableInput /t REG_DWORD \
        /d 0 /f >/dev/null
    WINEDEBUG=-all "$wineserver" -w >/dev/null 2>&1 || true
fi
copy_in "$vkd3d" d3d12.dll d3d12core.dll
for dll in $(printf '%s' "$dxvk_dlls" | tr , ' '); do copy_in "$dxvk" "$dll.dll"; done
# Microsoft's d3dcompiler_47 (larp-gpu calls D3DCompile): mandy's helper takes it from Leonida's copy or winetricks.
mandy_scripts=${LARP_MANDY_SCRIPTS:-$HOME/Code/GTA/mandy/scripts}
. "$mandy_scripts/linux-d3dcompiler.sh"
ensure_d3dcompiler "$WINEPREFIX" || exit 1
if [ "$dlss" = 1 ]; then
    for dll in nvapi64 nvofapi64; do
        if [ -f "$nvapi/$dll.dll" ]; then copy_in "$nvapi" "$dll.dll"; fi
    done
    ngx=${LARP_NVIDIA_WINE_DIR:-/usr/lib64/nvidia/wine}
    for dll in nvngx _nvngx; do
        if [ -f "$ngx/$dll.dll" ]; then copy_in "$ngx" "$dll.dll"
        else echo "play-linux: no $ngx/$dll.dll (the NVIDIA driver's Wine files): DLSS cannot start" >&2; fi
    done
    if ! grep -q 'NGXCore' "$WINEPREFIX/system.reg" 2>/dev/null; then
        WINEDEBUG=-all "$wine" reg add 'HKLM\SOFTWARE\NVIDIA Corporation\Global\NGXCore' /v FullPath /t REG_SZ \
            /d 'C:\Windows\System32' /f >/dev/null
        WINEDEBUG=-all "$wineserver" -w >/dev/null 2>&1 || true
    fi
fi

# --- The start. The log keeps everything; the terminal sees it too.
logs=$data/logs
mkdir -p "$logs"
ls -1t "$logs"/play-*.log 2>/dev/null | tail -n +10 | while read -r old; do rm -f -- "$old"; done
log=$logs/play-$(date +%Y%m%d-%H%M%S).log
echo "larp: ${console:-series-x} under $("$wine" --version 2>/dev/null) with VKD3D-Proton ($vkd3d_source)"

# --- LARP_NV_AFTERMATH=1: NVIDIA Aftermath for this run (vkd3d-proton's docs/aftermath.md), to name the shader and the
# resource of a GPU fault. Needs Nsight Graphics for Linux unpacked in ~/nvidia (LARP_NSIGHT names its folder). The
# driver's global mode (~/.nvidia-aftermath-rc: debug information and resource tracking; shader error reporting only
# with LARP_NV_AFTERMATH_SHADER_ERRORS=1, as it stops the card at reads it otherwise lets pass) and the crash-dump
# monitor last for the run only. The driver compiles every shader again with debug information: a first run is slow.
# Everything goes to logs/aftermath-<date>/: dumps/ (.nv-gpudmp), debuginfo/ (the driver's .nvdbg and vkd3d's SPIR-V),
# dxil/ (vodka's <hash>.<stage>.dxil, to map a faulting shader to vodka's hash), monitor.log. Read a dump with
# nv-aftermath-format -j -D debuginfo -B debuginfo dumps/*.nv-gpudmp.
aftermath=
if [ "${LARP_NV_AFTERMATH:-0}" = 1 ]; then
    nsight=${LARP_NSIGHT:-$(ls -d "$HOME"/nvidia/NVIDIA-Nsight-Graphics-* 2>/dev/null | sort -V | tail -n 1)}
    nsbin=$nsight/host/linux-desktop-nomad-x64
    if [ "$nvidia" != 1 ]; then
        echo "play-linux: LARP_NV_AFTERMATH=1 but no NVIDIA driver; left off" >&2
    elif [ ! -x "$nsbin/nv-aftermath-monitor" ]; then
        echo "play-linux: LARP_NV_AFTERMATH=1 but no Nsight Graphics in ${nsight:-~/nvidia}; left off" >&2
    elif pgrep -f nv-aftermath-monitor >/dev/null 2>&1; then
        echo "play-linux: an Aftermath monitor is already running; this run uses it" >&2
    else
        aftermath=$logs/aftermath-$(date +%Y%m%d-%H%M%S)
        mkdir -p "$aftermath/dumps" "$aftermath/debuginfo" "$aftermath/dxil"
        "$nsbin/nv-aftermath-control" --mode Global --debuginfo 1 --resource-tracking 1 \
            --shader-error-reporting "${LARP_NV_AFTERMATH_SHADER_ERRORS:-0}" --callstacks 0 > "$aftermath/control.log" 2>&1
        "$nsbin/nv-aftermath-monitor" --crashdump-dir "$aftermath/dumps" --debuginfo-dir "$aftermath/debuginfo" \
            > "$aftermath/monitor.log" 2>&1 &
        aftermath_end() {
            # The monitor writes the dump after the process is gone: wait for it (2 minutes at most) to stop growing.
            if [ "${status:-0}" != 0 ]; then
                echo "larp: Aftermath: waiting for the crash dump..."
                i=0
                while [ $i -lt 120 ] && [ -z "$(ls "$aftermath/dumps" 2>/dev/null)" ]; do sleep 1; i=$((i + 1)); done
                dump=$(ls "$aftermath/dumps"/*.nv-gpudmp 2>/dev/null | head -n 1)
                if [ -n "$dump" ]; then
                    size=-1
                    while [ "$(stat -c %s "$dump")" != "$size" ]; do size=$(stat -c %s "$dump"); sleep 3; done
                fi
            fi
            rm -f "$HOME/.nvidia-aftermath-rc"
            pkill -f -- "--crashdump-dir $aftermath/dumps" 2>/dev/null || true
            pkill -f -- "$nsbin/CrashReporter" 2>/dev/null || true
            echo "larp: Aftermath: $aftermath ($(ls "$aftermath/dumps" 2>/dev/null | wc -l) dump(s))"
        }
        trap aftermath_end EXIT
        export VKD3D_SHADER_DUMP_PATH="$aftermath/debuginfo"
        export LARP_SHADER_SAVE="$(winpath "$aftermath/dxil")"
        sleep 2
        echo "larp: Aftermath on (global mode, debug information, resource tracking): $aftermath"
    fi
fi
echo "larp: saves in $data_unix, log $log"
started=$(date '+%Y-%m-%d %H:%M:%S')
{
    status=0
    "$wine" "$runtime" "$@" || status=$?
    echo "$status" > "$log.status"
} 2>&1 | tee "$log"
status=$(cat "$log.status" 2>/dev/null || echo 1)
rm -f "$log.status"
echo "larp: ended (exit status $status); log: $log"

# --- The crash report: when the run ended badly (a status other than 0, an exception, a device removal, or an NVIDIA
# Xid in the kernel's log since the start), what tells why, in one file beside the logs (not rotated with them).
xids=$(journalctl -k --since "$started" --no-pager 2>/dev/null | grep -i 'NVRM: Xid' || true)
strip() { sed 's/\x1b\[[0-9;]*m//g' "$log"; }
if [ "$status" != 0 ] || [ -n "$xids" ] || strip | grep -a -q -E 'unhandled exception|device removal|device removed'; then
    report=$logs/crash-$(date +%Y%m%d-%H%M%S).txt
    title_crash=$(find "$data/data" -name '*.crash.log' -newermt "$started" 2>/dev/null | sort | tail -n 1)
    {
        echo "larp crash report: run started $started, ended $(date '+%Y-%m-%d %H:%M:%S'), exit status $status"
        echo "log: $log"
        echo "LARP_DIAG=${LARP_DIAG:-off} (LARP_DIAG=fault names a GPU fault's culprit)"
        echo "Aftermath: ${aftermath:-off} (its dumps are written after this report; LARP_NV_AFTERMATH=1 turns it on)"
        echo
        echo "== settings in the environment"
        env | grep -E '^(LARP|VKD3D|DXVK)_' | sort
        echo
        echo "== the kernel's NVIDIA lines since the start (Xid 13: a shader read unmapped memory; 109: the card hung)"
        echo "${xids:-none}"
        echo
        echo "== the title's own crash log ($title_crash)"
        [ -n "$title_crash" ] && head -n 20 "$title_crash" || echo "none"
        echo
        echo "== exceptions (the layer's, with the title's stack)"
        strip | grep -a -A 14 'unhandled exception' | head -n 30
        echo
        echo "== VKD3D-Proton's fault report and errors"
        strip | grep -a -i -E 'fault|use-after-free|breadcrumb|err:' | grep -a -v -E 'larp_gpu::|^ATTENTION|fixme:|EDID|colorimetry' | head -n 80
        echo
        echo "== the device removal: the layer's flights and its last frees"
        strip | grep -a 'device removal' | head -n 400
        strip | grep -a 'landing at the removal' | head -n 40
        echo
        echo "== a stall: no frame for 20 s and more, then every thread's stack at 25 s (the title's watchdog ends it at 30)"
        strip | grep -a 'larp_gpu::stall' | tail -n 6
        strip | grep -a -A 600 "every thread's stack follows" | tail -n +2 | head -n 600
        echo
        echo "== the title's pool that ran dry before (poolwatch): its last lines"
        strip | grep -a 'title pool 0x2B868553' | tail -n 12
        echo
        echo "== memory and frame rate, last lines"
        strip | grep -a "layer's memory on the host device" | tail -n 2
        strip | grep -a -E 'host::meter: [0-9.]+ fps' | tail -n 6
        echo
        echo "== the log's last 40 lines"
        strip | tail -n 40
    } > "$report" 2>&1
    echo "larp: crash report: $report"
fi
exit "$status"
