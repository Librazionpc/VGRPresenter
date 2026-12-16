#!/usr/bin/env bash
# Media > Buses end to end, on this machine's own buses (needs a bus called "The Table" and one called "Camera"):
# look, click a bus (preview), double-click it (take), GO LIVE, open New bus, take Camera, stop. Real clicks, so
# leave the mouse alone for the ~80 s. It goes live, so enabled outputs (NDI, HDMI) show the sources briefly.
#
# Prints what every bus card says at each step and saves build/busflow_<step>.png to look at.
#
# Usage:  bash tools/selftest/run_bus_flow_test.sh [wait-seconds]
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="$ROOT/build"
APP="appVGRPresenterUI.exe"
LOG="$BUILD/bus_flow_test.log"
ELOG="$BUILD/logs/engine.log"
WAIT_SECS="${1:-150}"
MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
QT_BIN="${QT_BIN:-/c/Qt/6.12.1/mingw_64/bin}"

if [ ! -f "$BUILD/$APP" ]; then
    echo "BUSFLOW: FAIL launch — $BUILD/$APP not found (build first)"
    exit 2
fi

stop_app() {
    powershell -NoProfile -Command \
        "Get-Process appVGRPresenterUI -ErrorAction SilentlyContinue | Stop-Process -Force" >/dev/null 2>&1
}
stop_app
sleep 2

BEFORE=$(wc -l < "$ELOG" 2>/dev/null || echo 0)
rm -f "$LOG" "$BUILD"/busflow_*.png
(
    cd "$BUILD" || exit 1
    VGR_SELFTEST=1 VGR_DEPLOY=0 VGR_BUSFLOW_TEST=1 PATH="$MINGW_BIN:$QT_BIN:$PATH" "./$APP" > "$LOG" 2>&1
) &
RUN_PID=$!

TICK=0
while [ "$TICK" -lt "$WAIT_SECS" ]; do
    grep -qa "\[SELFTEST-BUSFLOW\] done" "$LOG" 2>/dev/null && break
    kill -0 "$RUN_PID" 2>/dev/null || break
    sleep 1
    TICK=$((TICK + 1))
done
sleep 3
kill -0 "$RUN_PID" 2>/dev/null && stop_app
wait "$RUN_PID" 2>/dev/null

# One stream, in time order: the scenario's reports and what the engine said about the tap and the outputs.
tail -n +"$((BEFORE + 1))" "$ELOG" 2>/dev/null \
    | grep -a -E "SELFTEST-BUSFLOW|screen tap|camera tap|preview pixels asked|taken input layer|output frame sanity" \
    | tr -d '\r' | cut -c1-520

if grep -qa "\[SELFTEST-BUSFLOW\] done" "$LOG" 2>/dev/null \
   || tail -n +"$((BEFORE + 1))" "$ELOG" 2>/dev/null | grep -qa "\[SELFTEST-BUSFLOW\] done"; then
    echo "BUSFLOW: DONE (screenshots: build/busflow_*.png)"
else
    echo "BUSFLOW: FAIL missing — the scenario never finished"
    exit 3
fi
