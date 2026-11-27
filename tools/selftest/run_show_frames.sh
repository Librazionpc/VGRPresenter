#!/usr/bin/env bash
# ============================================================================
# tools/selftest/run_show_frames.sh — a SHOW slide on air, in Slide mode and in Scroll mode: the monitor tiles
# (QML) and the real NDI output (the engine) side by side, so a difference between what the operator sees on
# the wall and what NDI sends shows at once. (run_scroll_frames.sh does the same for The Table and the Bible.)
#
# WHAT IT DOES
#   1. launches the app with VGR_SELFTEST=1 VGR_SHOWFIT_TEST=1 (Main.qml: the show text-fit probe): the show is
#      opened on the Show page, its second slide (a chorus) is put ON AIR in Slide mode, then in Scroll mode;
#      each time the tiles are photographed and the probe logs `SHOWFITGRAB phase=<mode>` and holds ~10 s;
#   2. at each marker it lets NDI settle, then grabs the NDI source (tools/selftest/ndigrab.cpp).
#
# OUTPUT   build/show_frames/<mode>_tile<N>.png   the monitor tiles (0 = Main, 1 = Lower Third ...)
#          build/show_frames/<mode>_ndi.png       the NDI frame
#          last line:  SHOW_FRAMES: DONE modes=<n>
# Usage:   bash tools/selftest/run_show_frames.sh ["<show name>"] ["<NDI source>"]
#          (defaults: "3 THEY COME", "Lower Third")
# NOTE     it stops THIS build's running instances first, and leaves the Shows tab in Slide mode, off air.
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="$ROOT/build"
OUT="$BUILD/show_frames"
SHOW="${1:-3 THEY COME}"
SOURCE="${2:-Lower Third}"
MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
QT_BIN="${QT_BIN:-/c/Qt/6.11.1/mingw_64/bin}"
export PATH="$MINGW_BIN:$QT_BIN:$PATH"

mkdir -p "$OUT"
GRAB="$BUILD/scroll_frames/ndigrab.exe"
if [ ! -x "$GRAB" ]; then
    mkdir -p "$BUILD/scroll_frames"
    echo "== building ndigrab =="
    g++ -O1 -o "$GRAB" "$HERE/ndigrab.cpp" || { echo "SHOW_FRAMES: FAIL ndigrab-build"; exit 2; }
fi

BUILD_WIN="$(cygpath -w "$BUILD" 2>/dev/null || printf '%s' "$BUILD")"
stop_app() {
    powershell -NoProfile -Command \
        "Get-Process appVGRPresenterUI -ErrorAction SilentlyContinue | Where-Object { \$_.Path -and \$_.Path.StartsWith('$BUILD_WIN') } | Stop-Process -Force" \
        >/dev/null 2>&1
    sleep 2
}

stop_app
rm -f "$OUT"/*.png "$BUILD"/showfit_live_*.png
start=$(grep -a -c . "$BUILD/logs/engine.log" 2>/dev/null || echo 0)
( cd "$BUILD" && VGR_SELFTEST=1 VGR_SHOWFIT_TEST=1 VGR_SHOWFIT_NAME="$SHOW" \
    "./appVGRPresenterUI.exe" > "$OUT/stdout.log" 2>&1 ) &
app=$!

MODES=0
for mode in slide scroll; do
    got=0
    for _ in $(seq 1 180); do
        if tail -n +"$start" "$BUILD/logs/engine.log" 2>/dev/null | grep -a -q "SHOWFITGRAB phase=$mode"; then got=1; break; fi
        sleep 1
    done
    if [ "$got" -ne 1 ]; then
        echo "   no $mode marker (the probe did not put the show on air)"
        break
    fi
    sleep 4   # let the engine's NDI frame settle on the held slide
    "$GRAB" "$SOURCE" "$OUT/${mode}_ndi.png" > "$OUT/${mode}_ndigrab.txt" 2>&1
    sleep 1   # (the probe saves the tiles asynchronously)
    for f in "$BUILD"/showfit_live_${mode}_*.png; do
        [ -f "$f" ] && cp "$f" "$OUT/${mode}_tile${f##*_}"
    done
    echo "== $mode: $(ls "$OUT" | grep -c "^${mode}_") files  ($(tail -1 "$OUT/${mode}_ndigrab.txt"))"
    MODES=$((MODES + 1))
done

grep -a "SELFTEST-SHOWFIT" "$OUT/stdout.log" | sed 's/.*\[SELFTEST-SHOWFIT\]/   /' | head -20
for _ in $(seq 1 30); do kill -0 "$app" 2>/dev/null || break; sleep 1; done
kill "$app" 2>/dev/null
stop_app
echo "frames in: $OUT"
echo "SHOW_FRAMES: DONE modes=$MODES"
