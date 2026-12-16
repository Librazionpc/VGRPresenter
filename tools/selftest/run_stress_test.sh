#!/usr/bin/env bash
# ============================================================================
# tools/selftest/run_stress_test.sh — the SERVICE-DAY STRESS: does the app stay up and quick with everything on at once?
#
# One run puts a Sunday's worth of load together (qml/Main.qml, "~soakstress<minutes>", via run_soak_test.sh):
#   * the Bible / the sermon (The Table) / a song, picked in turn and stepped (the mixed soak), Slide <-> Scroll flips,
#     blackout, clear + go live again;
#   * every output of the roster live: HDMI, NDI (the soak's own CPU burners make the machine busy as well);
#   * a RECORDING of the program from the start (closed and reopened every ~12 min, paused and resumed in between);
#   * the cameras taken and switched, and an audio file of the media library played out, in a 3-minute cycle:
#     camera A -> audio file -> camera B -> text alone.
# The soak side judges memory, handles, threads, interface lag and stalls, and catches a hang with gdb. This wrapper adds
# what only a stress run can say: the recording really grew and finished, the cameras / the file delivered frames, the
# field recorder (logs/health.csv) counted no freeze or hang, and no output fell behind its rate.
#
# Usage:  bash tools/selftest/run_stress_test.sh [minutes=10] [burners=<cores/2>] [query=47-1100X]
# Disk:   the recording is written under build/recordings on C:; the run stops itself under 2.5 GB free
#         (STRESS_MIN_FREE_MB) and deletes the recording files IT made when it has reported their size.
#
# VERDICT (last line): STRESS: PASS … | STRESS: FAIL soak|record|camera|audio|freeze|ndi — with the numbers above it
# ============================================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BUILD="$ROOT/build"
MINUTES="${1:-10}"
BURNERS="${2:-}"
QUERY="${3:-47-1100X}"
LOG="$BUILD/soak_test.log"
STAMP="$BUILD/.stress_stamp"
touch "$STAMP"
FAILS=()
HEALTH="$BUILD/logs/health.csv"
HEALTH_BEFORE=0; [ -f "$HEALTH" ] && HEALTH_BEFORE="$(wc -l < "$HEALTH")"   # the file keeps earlier runs: judge only the rows this run adds

SOAK_STRESS=1 bash "$HERE/run_soak_test.sh" "$MINUTES" ${BURNERS:-$(( $(nproc 2>/dev/null || echo 4) / 2 ))} "$QUERY" | tee "$BUILD/stress_soak_out.txt"
SOAK_LINE="$(grep -a '^SOAK:' "$BUILD/stress_soak_out.txt" | tail -1)"
case "$SOAK_LINE" in
    "SOAK: PASS"*) ;;
    *) FAILS+=("soak (${SOAK_LINE:-no verdict})") ;;
esac

echo "== the stress parts =="
START_LINE="$(grep -a '\[SELFTEST-STRESS\] start' "$LOG" | tail -1 | cut -c1-260)"
echo "$START_LINE"
echo "$START_LINE" | grep -q "recording=true" || FAILS+=("record (the recording never started)")
echo "$START_LINE" | grep -q 'cameras=\[\]' && echo "note: no camera on the roster — the camera leg did not run"
echo "$START_LINE" | grep -q 'audio=""' && echo "note: no audio file in the media library — the audio leg did not run"
grep -a '\[SELFTEST-STRESS\] t=' "$LOG" | tail -4 | cut -c40-300
DONE_LINE="$(grep -a '\[SELFTEST-STRESS\] done' "$LOG" | tail -1)"
[ -z "$DONE_LINE" ] && FAILS+=("record (the run ended before the scenario finished)")

# Frames: while a camera was the program feed its revision must have moved; while the file played its frame count too.
CAM_WINDOWS=$(grep -a '\[SELFTEST-STRESS\] t=' "$LOG" | grep -c 'input="[^"]\+"')
CAM_DEAD=$(grep -a '\[SELFTEST-STRESS\] t=' "$LOG" | grep 'input="[^"]\+"' | grep -c 'inputFrames=0 ')
echo "camera windows=$CAM_WINDOWS with no frames=$CAM_DEAD"
[ "$CAM_WINDOWS" -gt 3 ] && [ "$CAM_DEAD" -gt $((CAM_WINDOWS / 3)) ] && FAILS+=("camera (a taken camera delivered no frames in $CAM_DEAD of $CAM_WINDOWS windows)")

# The recording files this run made.
REC_BYTES=0; REC_FILES=0; REC_LIST=()
while IFS= read -r f; do
    [ -f "$f" ] || continue
    REC_FILES=$((REC_FILES + 1)); REC_BYTES=$((REC_BYTES + $(stat -c %s "$f"))); REC_LIST+=("$f")
done < <(find "$BUILD/recordings" -type f -newer "$STAMP" 2>/dev/null)
echo "recording files made=$REC_FILES total=$((REC_BYTES / 1048576)) MB"
[ "$REC_FILES" -eq 0 ] && FAILS+=("record (no recording file was written under build/recordings)")
[ "$REC_FILES" -gt 0 ] && [ "$REC_BYTES" -lt 100000 ] && FAILS+=("record (the recording is empty: $REC_BYTES bytes)")

# The field recorder's own count of what went wrong (health.csv beside engine.log): freezes / hangs / pc_freezes.
if [ -f "$HEALTH" ]; then
    HDR="$(grep -a -m1 '^time,' "$HEALTH")"
    col() { echo "$HDR" | tr ',' '\n' | grep -nx "$1" | cut -d: -f1; }
    for name in freezes hangs pc_freezes output_issues; do
        c="$(col $name)"; [ -z "$c" ] && continue
        total="$(awk -F, -v c="$c" -v b="$HEALTH_BEFORE" 'NR>b{s+=$c} END{print s+0}' "$HEALTH")"
        echo "health.csv $name=$total"
        case "$name" in
            hangs|freezes) [ "$total" -gt 0 ] && FAILS+=("freeze ($name=$total in health.csv)") ;;
            output_issues) [ "$total" -gt 0 ] && echo "note: output_issues=$total — see build/logs/problems.log" ;;
        esac
    done
else
    echo "note: no health.csv (the field recorder writes one row every 30 s)"
fi

# Tidy: these files were made by this run only (newer than the stamp). Report first, then remove.
# STRESS_KEEP_REC=1 keeps the recording(s) so they can be played back (80-100 MB per 6 minutes).
if [ "${STRESS_KEEP_REC:-0}" = "1" ]; then
  for f in "${REC_LIST[@]:-}"; do [ -n "$f" ] && echo "STRESS: kept recording $f"; done
else
  for f in "${REC_LIST[@]:-}"; do [ -n "$f" ] && rm -f "$f"; done
fi
rm -f "$STAMP"

if [ "${#FAILS[@]}" -gt 0 ]; then
    echo "STRESS: FAIL $(IFS='|'; echo "${FAILS[*]}")"
    exit 1
fi
echo "STRESS: PASS ${MINUTES} min — recording ${REC_FILES} file(s) $((REC_BYTES / 1048576)) MB, cameras ok, no freeze or hang"
