#!/usr/bin/env bash
# The Media > Buses list, on this machine's own buses (needs at least one bus that is not in the list):
#   run 1  Add Bus offers only the buses not listed; adding one shows its card and creates nothing
#   run 2  a new process: the bus is still listed; "Remove from this list" takes it off and deletes nothing
#   run 3  Settings · Routing: a bus card offers Remove and no Delete, and a multi-select Delete leaves buses out
#          (no delete is confirmed)
# The buses it uses end up where they started. Saves build/buslist_*.png to look at.
#
# Usage:  bash tools/selftest/run_bus_list_test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="$ROOT/build"
APP="appVGRPresenterUI.exe"
MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
QT_BIN="${QT_BIN:-/c/Qt/6.12.1/mingw_64/bin}"

if [ ! -f "$BUILD/$APP" ]; then
    echo "BUSLIST: FAIL launch — $BUILD/$APP not found (build first)"
    exit 2
fi

stop_app() {
    powershell -NoProfile -Command \
        "Get-Process appVGRPresenterUI -ErrorAction SilentlyContinue | Stop-Process -Force" >/dev/null 2>&1
}

rm -f "$BUILD"/buslist_*.png
BUS_ID=-1   # the bus run 1 adds, so run 2 takes off that one and no other
for PHASE in 1 2 3; do
    LOG="$BUILD/bus_list_test_$PHASE.log"
    stop_app
    sleep 2
    rm -f "$LOG"
    (
        cd "$BUILD" || exit 1
        VGR_SELFTEST=1 VGR_DEPLOY=0 VGR_BUSLIST_TEST=$PHASE VGR_BUSLIST_ID=$BUS_ID PATH="$MINGW_BIN:$QT_BIN:$PATH" "./$APP" > "$LOG" 2>&1
    ) &
    RUN_PID=$!
    TICK=0
    while [ "$TICK" -lt 120 ]; do
        grep -qa "\[SELFTEST-BUSLIST\] done" "$LOG" 2>/dev/null && break
        kill -0 "$RUN_PID" 2>/dev/null || break
        sleep 1
        TICK=$((TICK + 1))
    done
    sleep 3
    kill -0 "$RUN_PID" 2>/dev/null && stop_app
    wait "$RUN_PID" 2>/dev/null

    echo "----- run $PHASE"
    grep -a "\[SELFTEST-BUSLIST\]" "$LOG" | tr -d '\r' | sed 's/.*\[SELFTEST-BUSLIST\] /  /'
    if ! grep -qa "\[SELFTEST-BUSLIST\] done failed=0" "$LOG"; then
        echo "BUSLIST: FAIL run $PHASE (log: $LOG)"
        exit 3
    fi
    if [ "$PHASE" = 1 ]; then
        BUS_ID="$(grep -a -o "\[SELFTEST-BUSLIST\] added id=[0-9]*" "$LOG" | grep -o "[0-9]*$" | tail -n 1)"
        [ -n "$BUS_ID" ] || { echo "BUSLIST: FAIL run 1 did not say which bus it added"; exit 3; }
    fi
done
echo "BUSLIST: PASS (screenshots: build/buslist_*.png)"
