#!/bin/bash
# Hardware spike for oculus-afterimage (docs/adr/0035-afterimage.md): does a picture that the helper prepares while the
# compositor owns the display stay on screen when that compositor exits, with no console in between? This is the
# question for nvidia-open (nvidia-drm modeset=1), i915 and amdgpu. The stock kernel has no /dev/fb0
# (CONFIG_FB_DEVICE is off), so the helper works through DRM dumb buffers instead.
#
# THIS ENDS THE GRAPHICAL SESSION (it stops greetd). Save your work, close the apps, then run it from a text console
# (Ctrl+Alt+F3, log in) or over SSH:
#
#     tests/hardware-spike.sh [path-to-oculus-afterimage]
#
# It asks for sudo, does everything itself, writes the results to .build/afterimage-spike/results-<time>.txt next to
# the repository, leaves greetd running and asks three questions on the console. Hands off the keyboard until it
# asks: the test runs on VT 1 and the questions come on VT 3.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
HELPER=${1:-$ROOT/.build/afterimage-spike/oculus-afterimage}
# The console the script was started on; chvt goes back to it at the end
QUESTION_VT=${QUESTION_VT:-$(tty 2>/dev/null | sed -n 's|^/dev/tty\([0-9]\+\)$|\1|p')}
QUESTION_VT=${QUESTION_VT:-3}
OUTDIR=$ROOT/.build/afterimage-spike

if [ "$(id -u)" != 0 ]; then
    exec sudo -E QUESTION_VT="$QUESTION_VT" "$0" "$@"
fi

[ -x "$HELPER" ] || { echo "No helper at $HELPER (build it, or pass its path)"; exit 2; }
command -v python3 >/dev/null || { echo "python3 is needed"; exit 2; }
mkdir -p "$OUTDIR"
RESULTS=$OUTDIR/results-$(date +%Y%m%d-%H%M%S).txt
WORK=$(mktemp -d /run/afterimage-spike.XXXXXX)
HELPER_PID=
FIFO=$WORK/release
HELPER_LOG=$WORK/helper.log

log() { printf '%s  %s\n' "$(date +%H:%M:%S.%N | cut -c1-12)" "$*" | tee -a "$RESULTS"; }
section() { { printf '\n=== %s ===\n' "$*"; } | tee -a "$RESULTS"; }
dump() { { printf '$ %s\n' "$*"; sh -c "$*" 2>&1; } >> "$RESULTS"; }

release_helper() {
    if [ -n "$HELPER_PID" ] && kill -0 "$HELPER_PID" 2>/dev/null; then
        echo > "$FIFO" 2>/dev/null
        for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$HELPER_PID" 2>/dev/null || break; sleep 0.3; done
        kill "$HELPER_PID" 2>/dev/null
    fi
    HELPER_PID=
}

cleanup() {
    release_helper
    # Whatever happened, leave the machine with its login screen
    systemctl start greetd >/dev/null 2>&1
    chown -R "${SUDO_USER:-root}" "$OUTDIR" 2>/dev/null
    rm -rf "$WORK"
}
trap cleanup EXIT

# --- 1. what is here -------------------------------------------------------------------------------------------------
section "System"
dump 'date -Is; uname -r; head -3 /etc/os-release'
dump 'rpm -q kmod-nvidia nvidia-kmod-common 2>/dev/null; cat /sys/module/nvidia/version'
dump 'for p in modeset fbdev; do echo nvidia_drm.$p=$(cat /sys/module/nvidia_drm/parameters/$p 2>/dev/null); done'
dump 'for c in /sys/class/drm/card[0-9]; do echo "$c $(basename $(readlink $c/device/driver 2>/dev/null))"; done'
dump 'for s in /sys/class/drm/card*-*/status; do d=$(dirname $s); echo "$d $(cat $s) $(cat $d/enabled) $(head -1 $d/modes)"; done'
dump 'ls -l /dev/dri/ /dev/fb* 2>&1'
dump 'for v in /sys/class/vtconsole/vtcon*; do echo "$v name=$(cat $v/name) bind=$(cat $v/bind)"; done'
dump 'systemctl is-active greetd kmsconvt@tty1 getty@tty1'
dump 'loginctl list-sessions --no-legend'

MODE=$(for s in /sys/class/drm/card*-*/status; do d=$(dirname "$s"); [ "$(cat "$s")" = connected ] && head -1 "$d/modes"; done | head -1)
MODE=${MODE:-1920x1080}
log "Test picture size: $MODE"

# --- 2. the test picture ---------------------------------------------------------------------------------------------
# Red left half, blue right half, white diagonals, a dark "panel" bar with white blocks, a green square bottom right.
# Console text is white on black, so it cannot be mistaken for this.
python3 - "$WORK/test.png" "$MODE" <<'PYEOF'
import sys, zlib, struct
path, mode = sys.argv[1], sys.argv[2]
w, h = (int(v) for v in mode.split("x"))
rows = bytearray()
for y in range(h):
    rows.append(0)
    line = bytearray()
    for x in range(w):
        if y < 48:
            c = (255, 255, 255) if (x // 40) % 4 == 1 and 12 < y < 36 else (30, 30, 36)
        elif abs(x - y * w // h) < 4 or abs(x - (h - y) * w // h) < 4:
            c = (255, 255, 255)
        elif x > w - 160 and y > h - 160:
            c = (0, 200, 0)
        elif x < w // 2:
            c = (200, 30, 40)
        else:
            c = (30, 60, 200)
        line += bytes(c)
    rows += line
def chunk(t, d):
    b = t + d
    return struct.pack(">I", len(d)) + b + struct.pack(">I", zlib.crc32(b) & 0xffffffff)
open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                       + chunk(b"IDAT", zlib.compress(bytes(rows), 3)) + chunk(b"IEND", b""))
PYEOF

# --- 3. the test -------------------------------------------------------------------------------------------------------
# The same order as a real login: the greeter's compositor owns the display, the helper prepares, the compositor exits.
section "Test"
log "Restarting greetd so that the greeter's compositor owns the display (the graphical session ends now)"
systemctl stop greetd
sleep 2
systemctl start greetd
chvt 1
sleep 12
dump 'systemctl is-active greetd'

mkfifo "$FIFO"
"$HELPER" --paint "$WORK/test.png" < "$FIFO" > "$HELPER_LOG" 2>&1 &
HELPER_PID=$!
exec 9> "$FIFO"
sleep 2
cat "$HELPER_LOG" >> "$RESULTS"
if ! grep -q '^armed' "$HELPER_LOG"; then
    log "RESULT: the helper could not prepare a display: $(tr '\n' ' ' < "$HELPER_LOG")"
    exit 1
fi
log "STEP A: helper armed while the greeter owns the display ($(grep '^armed' "$HELPER_LOG"))"
dump 'ls -l /proc/'"$HELPER_PID"'/fd | grep -c dri'
sleep 3

log "STEP C: stopping greetd; the greeter's compositor exits. WATCH THE SCREEN"
T0=$(date +%s%3N)
systemctl stop greetd
sleep 1
log "helper says: $(grep '^shown' "$HELPER_LOG" | tr '\n' ' ') (stop started at $T0 ms)"
sleep 14
dump 'systemctl is-active kmsconvt@tty1 getty@tty1 | tr "\n" " "'
dump 'journalctl -k --since "-40s" --no-pager | tail -30'
dump 'cat '"$HELPER_LOG"

log "STEP D: starting greetd again while the helper still holds the display (the next compositor must be able to take it)"
systemctl start greetd
sleep 12
dump 'systemctl is-active greetd'
dump 'journalctl -u greetd -b --no-pager | tail -8'
dump 'journalctl -k --since "-20s" --no-pager | tail -20'

log "STEP E: helper lets go"
echo >&9
exec 9>&-
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do kill -0 "$HELPER_PID" 2>/dev/null || break; sleep 0.3; done
HELPER_PID=
cat "$HELPER_LOG" >> "$RESULTS"
sleep 2
chvt "$QUESTION_VT"
sleep 1

# --- 4. back to where the script was started --------------------------------------------------------------------------
chvt "$QUESTION_VT"
section "Done"
log "Results: $RESULTS"
log "Observations to report: what was on screen during STEP C (the red/blue picture, console text, or black, and for how long), and whether the greeter came up normally in STEP D"
{
    echo
    echo "Done. greetd is running. Tell Claude what you saw:"
    echo "  STEP C (greetd stopped): picture / console text / black, and for how long?"
    echo "  STEP D (greetd started again): did the greeter come up normally, any black gap?"
    echo "Press Ctrl+Alt+F1 for the login screen. Results: $RESULTS"
} > /dev/tty"$QUESTION_VT" 2>/dev/null
