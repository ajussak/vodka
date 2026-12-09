#!/bin/sh
# A session of its own for larp: gamescope straight on the card (DRM backend, no desktop behind it), the user's
# PipeWire for the sound, and scripts/play-linux.sh in it. When the game ends, so does the session.
#
#   scripts/session-linux.sh [--desktop-entry] [play-linux.sh arguments]
#
# Two ways in:
#   - from a text console (Ctrl+Alt+F3, log in): scripts/session-linux.sh
#   - from GDM's session menu (the gear at the password prompt), once the entry is installed:
#       scripts/session-linux.sh --desktop-entry | sudo tee /usr/share/wayland-sessions/vodka.desktop
#
# Without GNOME behind it the card's memory is the game's (the desktop held about 0.9 GB of the 8 GB): the session
# puts its own memory budgets in place of the desktop's (the profile's LARP_STREAM_BUDGET and LARP_CARD_BUDGET).
#
# The profile's settings for the session (the environment wins over them, as in play-linux.sh):
#   LARP_SESSION_WIDTH, LARP_SESSION_HEIGHT  the screen's mode (gamescope's -W/-H); else the screen's own
#   LARP_SESSION_GAME_WIDTH, LARP_SESSION_GAME_HEIGHT  the size gamescope gives the game (its -w/-h), which gamescope
#                   scales to the screen; else the screen's. (On a card of 8 GB or less play-linux.sh already has the
#                   game present at its own output size, LARP_LEGACY_UI=0, and gamescope scales that.)
#   LARP_SESSION_REFRESH  the game's frame rate cap (gamescope's -r); else none
#   LARP_SESSION_GAMESCOPE  more gamescope arguments, as words (e.g. --adaptive-sync)
#   LARP_SESSION_STREAM_BUDGET  the game's streamed-memory budget here (MB); else default, the game's own (3977 MB as
#                   a Series S, 6236 as a Series X), in place of the profile's LARP_STREAM_BUDGET
#   LARP_SESSION_CARD_BUDGET  the card memory larp goes by here (MB, --card-budget), in place of the profile's
#                   LARP_CARD_BUDGET; else 5600, the desktop's 4800 and the 0.8 GB GNOME held. none: no budget, which
#                   hung the card in 12 min (Xid 109 CTX SWITCH TIMEOUT, 2026-12-06), as 5600 did beside GNOME
#   LARP_SESSION_SCANOUT  1: gamescope may put the game's images on the screen as they are (direct scan-out); else 0,
#                   gamescope composes every frame (--force-composition): the picture glitched all along with scan-out
#                   on NVIDIA 620.73 (2026-12-06; scan-out suspected, not yet confirmed)
#   LARP_SESSION_WSI  0: the game presents through Xwayland, not gamescope's Vulkan layer (ENABLE_GAMESCOPE_WSI=0);
#                   else 1
# The session's own log is ~/.local/share/vodka/logs/session-*.log; the game's stays play-*.log.

set -u

here=$(cd "$(dirname "$0")" && pwd)

if [ "${1:-}" = --desktop-entry ]; then
    cat <<EOF
[Desktop Entry]
Name=vodka
Comment=larp alone under gamescope, with PipeWire
Exec=$here/session-linux.sh
Type=Application
DesktopNames=gamescope
EOF
    exit 0
fi

data=${XDG_DATA_HOME:-$HOME/.local/share}/vodka
profile=${LARP_PLAY_PROFILE:-${XDG_CONFIG_HOME:-$HOME/.config}/vodka/play-linux.env}
mkdir -p "$data/logs"
ls -1t "$data/logs"/session-*.log 2>/dev/null | tail -n +5 | while read -r old; do rm -f -- "$old"; done
exec >"$data/logs/session-$(date +%Y%m%d-%H%M%S).log" 2>&1

# --- The profile's LARP_SESSION_* lines, read and never run, as play-linux.sh reads its lines.
if [ -r "$profile" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
        case $line in LARP_SESSION_*=*) ;; *) continue ;; esac
        name=${line%%=*}
        value=${line#*=}
        eval "set_already=\${$name+x}"
        [ -z "$set_already" ] || continue
        export "$name=$value"
    done < "$profile"
fi

# --- What a desktop session would have set up.
: "${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
export XDG_RUNTIME_DIR XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=gamescope
# Neither a desktop's display nor its Wayland: gamescope gives Wine its own Xwayland (DISPLAY).
unset DISPLAY WAYLAND_DISPLAY

# --- PipeWire: the user's own services (socket-started; started here in case nothing asked for them yet). Wine's
# winepulse speaks to pipewire-pulse.
systemctl --user import-environment XDG_RUNTIME_DIR XDG_SESSION_TYPE XDG_CURRENT_DESKTOP 2>/dev/null || true
systemctl --user start pipewire.socket pipewire-pulse.socket pipewire.service wireplumber.service pipewire-pulse.service \
    || echo "session: PipeWire did not start (systemctl --user); the game will have no sound"
i=0
while [ $i -lt 50 ] && [ ! -S "$XDG_RUNTIME_DIR/pulse/native" ]; do sleep 0.1; i=$((i + 1)); done
[ -S "$XDG_RUNTIME_DIR/pulse/native" ] || echo "session: no $XDG_RUNTIME_DIR/pulse/native; the game will have no sound"

# --- The session's memory budgets in place of the desktop's (play-linux.sh lets the environment win over its profile:
# LARP_CARD_BUDGET set and empty is no budget).
card_budget=${LARP_SESSION_CARD_BUDGET:-5600}
[ "$card_budget" != none ] || card_budget=
export LARP_STREAM_BUDGET="${LARP_SESSION_STREAM_BUDGET:-default}" LARP_CARD_BUDGET="$card_budget"

# --- gamescope on the card. The game's resolution stays play-linux.sh's (--resolution, LARP_RESOLUTION).
[ "${LARP_SESSION_WSI:-1}" != 0 ] || export ENABLE_GAMESCOPE_WSI=0
set -- --backend drm --force-grab-cursor ${LARP_SESSION_GAMESCOPE:-} -- "$here/play-linux.sh" "$@"
[ "${LARP_SESSION_SCANOUT:-0}" = 1 ] || set -- --force-composition "$@"
[ -z "${LARP_SESSION_REFRESH:-}" ] || set -- -r "$LARP_SESSION_REFRESH" "$@"
[ -z "${LARP_SESSION_HEIGHT:-}" ] || set -- -H "$LARP_SESSION_HEIGHT" "$@"
[ -z "${LARP_SESSION_WIDTH:-}" ] || set -- -W "$LARP_SESSION_WIDTH" "$@"
[ -z "${LARP_SESSION_GAME_HEIGHT:-}" ] || set -- -h "$LARP_SESSION_GAME_HEIGHT" "$@"
[ -z "${LARP_SESSION_GAME_WIDTH:-}" ] || set -- -w "$LARP_SESSION_GAME_WIDTH" "$@"
echo "session: gamescope $*"
exec gamescope "$@"
