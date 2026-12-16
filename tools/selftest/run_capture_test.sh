#!/usr/bin/env bash
# ============================================================================
# tools/selftest/run_capture_test.sh — does a DISPLAY and an open WINDOW reach the program as a live input?
#
# Written for the Qt 6.12 migration (docs/platform/qt612_migration.md, wave 1): displays and windows are
# captured by Qt Multimedia on every OS (QScreenCapture / QWindowCapture, QtVideoDevices) instead of the
# Windows GDI grabber. The scenario (Main.qml, VGR_CAPTURE_TEST=1):
#
#   1. asks for the full device roster (EngineBridge.refreshDevices) and reports what it lists:
#        [SELFTEST-CAPTURE] list displays=N windows=M own=K
#      own = windows of THIS app in the list (must be 0: capturing our own output feeds it back);
#   2. takes the first display, then the first open window, as the live input (LiveOutputService.takeInput,
#      the operator's path) and, after a warm-up, counts the frames that reached the compositor for 5 s:
#        [SELFTEST-CAPTURE] measured kind=display|window label="…" revs=N fps=X failure="…"
#   3. clears the input and quits ([SELFTEST-CAPTURE] done).
#
# A still screen sends few frames (Windows Graphics Capture delivers a frame when something CHANGED, the old
# grabber re-sent the same picture ~60 times a second), so the verdict is "frames arrived, nothing failed";
# fps is reported, not judged.
#
# VERDICT (last line, greppable):
#   CAPTURE: PASS display=<fps> window=<fps>|none
#   CAPTURE: FAIL launch | FAIL missing | FAIL own | FAIL display | FAIL window
#
# Usage:  bash tools/selftest/run_capture_test.sh [wait-seconds]
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="$ROOT/build"
APP="appVGRPresenterUI.exe"
LOG="$BUILD/capture_test.log"
WAIT_SECS="${1:-120}"

if [ -d /c/msys64/ucrt64/bin ]; then
    MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
    QT_BIN="${QT_BIN:-/c/Qt/6.12.1/mingw_64/bin}"
else
    MINGW_BIN="${MINGW_BIN:-C:/msys64/ucrt64/bin}"
    QT_BIN="${QT_BIN:-C:/Qt/6.12.1/mingw_64/bin}"
fi

if [ ! -f "$BUILD/$APP" ]; then
    echo "CAPTURE: FAIL launch — $BUILD/$APP not found (build first)"
    exit 2
fi

echo "== stopping any running instance =="
powershell -NoProfile -Command \
    "Get-Process appVGRPresenterUI -ErrorAction SilentlyContinue | Stop-Process -Force" \
    >/dev/null 2>&1
sleep 2

rm -f "$LOG"
echo "== launching with VGR_SELFTEST=1 VGR_DEPLOY=0 VGR_CAPTURE_TEST=1 (log -> $LOG) =="
(
    cd "$BUILD" || exit 1
    VGR_SELFTEST=1 VGR_DEPLOY=0 VGR_CAPTURE_TEST=1 \
        PATH="$MINGW_BIN:$QT_BIN:$PATH" \
        "./$APP" > "$LOG" 2>&1
) &
RUN_PID=$!

TICK=0
while [ "$TICK" -lt "$WAIT_SECS" ]; do
    if grep -qa "\[SELFTEST-CAPTURE\] done" "$LOG" 2>/dev/null; then
        break
    fi
    if ! kill -0 "$RUN_PID" 2>/dev/null; then
        break
    fi
    sleep 1
    TICK=$((TICK + 1))
done

WAITED=0
while kill -0 "$RUN_PID" 2>/dev/null && [ "$WAITED" -lt 15 ]; do
    sleep 1
    WAITED=$((WAITED + 1))
done
if kill -0 "$RUN_PID" 2>/dev/null; then
    powershell -NoProfile -Command \
        "Get-Process appVGRPresenterUI -ErrorAction SilentlyContinue | Stop-Process -Force" \
        >/dev/null 2>&1
fi
wait "$RUN_PID" 2>/dev/null

echo "== scenario output =="
grep -a "\[SELFTEST-CAPTURE\]" "$LOG" 2>/dev/null

LIST="$(grep -a "\[SELFTEST-CAPTURE\] list" "$LOG" 2>/dev/null | tail -1)"
if [ -z "$LIST" ]; then
    echo "(the scenario never ran — see $LOG)"
    echo "CAPTURE: FAIL missing"
    exit 5
fi
OWN="$(printf '%s\n' "$LIST" | grep -o 'own=[0-9]*' | cut -d= -f2)"
if [ "${OWN:-0}" != "0" ]; then
    echo "CAPTURE: FAIL own — ${OWN} of this app's own windows are offered as capture sources"
    exit 6
fi

field() { printf '%s\n' "$1" | grep -o "$2=[0-9.]*" | cut -d= -f2; }
failure() { printf '%s\n' "$1" | sed -n 's/.*failure="\([^"]*\)".*/\1/p'; }

DISPLAY_LINE="$(grep -a "\[SELFTEST-CAPTURE\] measured kind=display" "$LOG" 2>/dev/null | tail -1)"
if [ -z "$DISPLAY_LINE" ] || [ "$(field "$DISPLAY_LINE" revs)" = "0" ] || [ -n "$(failure "$DISPLAY_LINE")" ]; then
    echo "CAPTURE: FAIL display — no frames from the display (${DISPLAY_LINE:-no measurement})"
    exit 7
fi
WINDOW_LINE="$(grep -a "\[SELFTEST-CAPTURE\] measured kind=window" "$LOG" 2>/dev/null | tail -1)"
WINDOW_FPS="none"
if [ -n "$WINDOW_LINE" ]; then
    if [ "$(field "$WINDOW_LINE" revs)" = "0" ] || [ -n "$(failure "$WINDOW_LINE")" ]; then
        echo "CAPTURE: FAIL window — no frames from the window (${WINDOW_LINE})"
        exit 8
    fi
    WINDOW_FPS="$(field "$WINDOW_LINE" fps)"
fi

echo "CAPTURE: PASS display=$(field "$DISPLAY_LINE" fps) window=${WINDOW_FPS}"
exit 0
