#!/usr/bin/env bash
# ============================================================================
# tools/selftest/run_ndi_reenable.sh — NDI switched OFF and ON again while a Scroll walk is live.
#
# The report: "after I disabled the NDI output and activated it back, NDI takes the wrong (scroll) look and the
# scroll runs too fast". This launches the app on a live table walk in Scroll mode (the ~soak scenario keeps it
# walking), and the VGR_NDIREENABLE_TEST probe (qml/Main.qml, selfTestNdiReenable) switches the first enabled NDI
# output off and back on with OutputListModel.setEnabled — the call the wall's and Routing's on/off buttons make.
# It logs the NDI output's own Scroll column (solved size, line table, lines its box holds) and the active style's,
# before and after; this script photographs the real NDI picture at those two moments (two frames each, 400 ms
# apart, to see it walk) into build/ndi_reenable/.
#
# Usage:  bash tools/selftest/run_ndi_reenable.sh [query=47-1100X]
# Verdict (last line):  NDI_REENABLE: SAME | DIFFERS (the column numbers before vs after) | NOTRUN
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="${SELFTEST_BUILD_DIR:-$ROOT/build}"
OUT="$BUILD/ndi_reenable"
QUERY="${1:-47-1100X}"
LOG="$OUT/app.log"
mkdir -p "$OUT"
rm -f "$OUT"/*.png "$LOG"
MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
QT_BIN="${QT_BIN:-/c/Qt/6.11.1/mingw_64/bin}"
GRAB="$BUILD/scroll_frames/ndigrab.exe"
if [ ! -x "$GRAB" ]; then
    mkdir -p "$BUILD/scroll_frames"
    echo "== building ndigrab =="
    PATH="$MINGW_BIN:$PATH" g++ -O1 -o "$GRAB" "$HERE/ndigrab.cpp" \
        || { echo "NDI_REENABLE: NOTRUN ndigrab-build"; exit 2; }
fi

cd "$BUILD" || exit 2
VGR_SELFTEST=1 VGR_NDIREENABLE_TEST="${NDIRE_MODE:-1}" VGR_TABLEWALK_TEST=1 VGR_TABLEWALK_QUERY="live:${QUERY}~soak4" \
    PATH="$MINGW_BIN:$QT_BIN:$PATH" ./appVGRPresenterUI.exe > "$LOG" 2>&1 < /dev/null &
APP=$!

grab() {   # $1 = phase
    for n in 1 2; do
        "$GRAB" "Lower Third" "$OUT/ndi_$1_$n.png" > "$OUT/ndi_$1_$n.txt" 2>&1
        sleep 0.4
    done
}
DEADLINE=$(( $(date +%s) + 420 ))
DID_BEFORE=""; DID_AFTER=""
while kill -0 "$APP" 2>/dev/null; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { kill "$APP" 2>/dev/null; break; }
    if [ -z "$DID_BEFORE" ] && grep -aq "\[SELFTEST-NDIRE\] grab before" "$LOG"; then grab before; DID_BEFORE=1; fi
    if [ -z "$DID_AFTER" ] && grep -aq "\[SELFTEST-NDIRE\] grab after" "$LOG"; then grab after; DID_AFTER=1; fi
    sleep 0.5
done

echo "== probe =="
grep -a "\[SELFTEST-NDIRE\]" "$LOG" | sed 's/.*\[SELFTEST-NDIRE\]/[NDIRE]/' | cut -c1-320
echo "== NDI frames: $OUT =="
ls "$OUT"/*.png 2>/dev/null
BEFORE="$(grep -a "\[SELFTEST-NDIRE\] before" "$LOG" | sed 's/.*style=[^ ]* ([^)]*) //; s/ abs=.*//')"
AFTER="$(grep -a "\[SELFTEST-NDIRE\] after" "$LOG" | sed 's/.*style=[^ ]* ([^)]*) //; s/ abs=.*//')"
if [ -z "$BEFORE" ] || [ -z "$AFTER" ]; then
    echo "NDI_REENABLE: NOTRUN (the probe did not reach both measurements)"
    exit 2
fi
if [ "$BEFORE" = "$AFTER" ]; then
    echo "NDI_REENABLE: SAME — the NDI output's Scroll column is the same before and after"
else
    echo "NDI_REENABLE: DIFFERS"
    echo "   before: $BEFORE"
    echo "   after:  $AFTER"
fi
