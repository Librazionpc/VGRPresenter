#!/usr/bin/env bash
# ============================================================================
# tools/make_installer.sh — build the USER-FACING installer. THE one release command on every OS:
#   Windows  → dist/VGRPresenter-Setup-<version>.exe            (this file, below)
#   Linux    → dist/VGRPresenter-Setup-<version>-linux-<arch>.AppImage   (tools/make_installer_unix.sh)
#   macOS    → dist/VGRPresenter-Setup-<version>-macos-<arch>.dmg        (tools/make_installer_unix.sh)
# Run it the same way everywhere; it picks the platform's flow and reads the version from one place.
#
# (Windows flow:)
#
# The end user downloads ONE exe and runs it: everything is inside (app + Qt +
# MinGW runtime), it installs per-user with no admin prompt, adds Start-menu /
# desktop shortcuts and the .vgr file association, and can seed the operator's
# data (installer/seed-data/) onto a fresh machine without ever overwriting
# anything that exists.
#
# Steps:
#   1. tools/make_portable.sh --release   (Release build → deploy → smoke test
#                                          on a clean PATH → zip as a bonus)
#  1b. SEED: generate the shipped design catalogs from the engine itself
#      (bps_cli --dump-catalogs) and bundle this machine's configuration
#      (tools/make_seed_config.mjs → assets/settings.shipped.json + the seed
#      data). A catalog is never hand-copied: that is how the shipped templates
#      once carried the fonts of the PC they were copied from.
#   2. clean transient state (logs/enginedata/crashes) out of dist/
#   3. compile with Inno Setup (ISCC) → dist/VGRPresenter-Setup-<version>.exe
#
# The version is read from the canonical source (SettingsService.cpp) — never
# pass it by hand; use tools/set_version.sh first when it should change.
#
# Prereqs (once): winget install JRSoftware.InnoSetup
#
# Verdict line:
#   INSTALLER: PASS          exit 0
#   INSTALLER: FAIL <stage>  exit 1
#
# Platform guards — so ONE command can sit in a CI matrix or a release checklist for every OS and each machine
# only builds what it is meant to:
#   --windows-only   build only on Windows            (the Inno Setup .exe)
#   --linux-only     build only on Linux              (the AppImage)
#   --unix-only      build on Linux or macOS          (the AppImage / the .dmg)
# On any other OS the script prints "INSTALLER: SKIP ..." and exits 0 — a skip is not a failure. With no flag it
# builds for whatever OS it runs on, as before. Anything else on the command line is passed through unchanged.
#
# Logging:
#   default      a DEBUG LOGGING build (assets/debug-logging.flag is shipped): the installed app writes the full
#                engine.log, so a test laptop's log is complete. The log is <install folder>logsengine.log.
#   --quiet      ships deployment mode: warnings and errors only, no technical toasts. Use it for the real release.
#
# Seed data (Windows):
#   default      every build REFRESHES installer/seed-data from this machine (dev-profile settings and kernel, the
#                Shows library, Bibles, The Table, templates), so what ships is whatever is on the building machine.
#   --keep-seed  ships installer/seed-data EXACTLY as it is: nothing is copied into it from this machine. Curate the
#                folder by hand (remove test styles/outputs, trim the shows) and build with this flag. Only the
#                engine's own design catalogs (overlays.json) are still regenerated, because they must match the build.
#
# NOTE: nothing here pushes to GitHub — publishing stays a manual decision.
# ============================================================================
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || (cd "$(dirname "$0")/.." && pwd))"

# ---- Platform guards (--windows-only / --linux-only / --unix-only) ----------------------------------------
ONLY=""
KEEP_SEED=""
QUIET_BUILD=""
PASS_ARGS=()
for arg in "$@"; do
    case "$arg" in
        --keep-seed) KEEP_SEED=1 ;;
        --quiet) QUIET_BUILD=1 ;;
        --windows-only|--linux-only|--unix-only)
            if [ -n "$ONLY" ] && [ "$ONLY" != "$arg" ]; then
                echo "make_installer: $ONLY and $arg cannot be combined"
                echo "INSTALLER: FAIL usage"
                exit 1
            fi
            ONLY="$arg" ;;
        *) PASS_ARGS+=("$arg") ;;
    esac
done
set -- "${PASS_ARGS[@]+"${PASS_ARGS[@]}"}"
if [ -n "$ONLY" ]; then
    HOST_OS="$(uname -s)"
    case "$ONLY:$HOST_OS" in
        --windows-only:MINGW*|--windows-only:MSYS*|--windows-only:CYGWIN*) ;;
        --linux-only:Linux*) ;;
        --unix-only:Linux*|--unix-only:Darwin*) ;;
        *)
            echo "make_installer: $ONLY given, and this host is $HOST_OS — nothing to build here."
            echo "INSTALLER: SKIP ($ONLY, host $HOST_OS)"
            exit 0 ;;
    esac
fi

# ONE RELEASE COMMAND ON EVERY OS. On Linux and macOS this hands over, unchanged, to the same flow for
# that platform (release build → seed → AppImage / signed .app in a .dmg, named
# VGRPresenter-Setup-<version>-<os>-<arch>.<ext>, same version source, same verdict lines). Only Windows
# continues below, to the Inno Setup .exe.
case "$(uname -s)" in
    Linux*|Darwin*) exec bash "$ROOT/tools/make_installer_unix.sh" "$@" ;;
esac

DIST="$ROOT/dist/VGRPresenter"
# Same overrides as dev_cycle/make_portable: bps_cli needs the msys2 runtime AND the Qt runtime on PATH
# (it links the engine, which links Qt Gui). Without Qt there Windows shows a missing-DLL popup instead of
# printing anything, so the seed step failed with no reason on a shell that did not already carry Qt.
MINGW_BIN="${MINGW_BIN:-/c/msys64/ucrt64/bin}"
QT_BIN="${QT_BIN:-/c/Qt/6.11.1/mingw_64/bin}"
NODE_BIN="${NODE_BIN:-node}"

ISCC=""
for candidate in \
    "$LOCALAPPDATA/Programs/Inno Setup 6/ISCC.exe" \
    "/c/Program Files (x86)/Inno Setup 6/ISCC.exe" \
    "/c/Program Files/Inno Setup 6/ISCC.exe"; do
    [ -f "$candidate" ] && ISCC="$candidate" && break
done
if [ -z "$ISCC" ]; then
    echo "Inno Setup not found — install once:  winget install JRSoftware.InnoSetup"
    echo "INSTALLER: FAIL prereqs"
    exit 1
fi

# ---- 1. Release build + deploy (+ smoke test on a clean PATH) ----------------
if ! bash "$ROOT/tools/make_portable.sh" --release; then
    echo "INSTALLER: FAIL build"
    exit 1
fi

VER="$(grep -oE 'kAppVersion = "[^"]+"' "$ROOT/qml/services/SettingsService.cpp" \
    | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
[ -n "$VER" ] || { echo "INSTALLER: FAIL version"; exit 1; }

# ---- 1b. SEED: catalogs FROM THE CODE, configuration FROM THIS MACHINE ------
# Two different jobs, both here so the installer can never ship a stale copy:
#
#   * the design catalogs are GENERATED (bps_cli --dump-catalogs): they are the
#     engine's own shipped designs, with the font-free blocks and the catalog
#     revision this build carries. Hand-copying them is what put one machine's
#     fonts into every other machine's templates.
#   * the CONFIGURATION is snapshotted from this machine (make_seed_config.mjs),
#     with this PC's absolute paths stripped. The app adopts a shipped value only
#     where an install has none of its own, so an update arrives configured and
#     nobody has to set the app up again.
SEED_DIR="$ROOT/installer/seed-data"
CLI="$ROOT/build-release/bps_cli.exe"
[ -f "$CLI" ] || CLI="$ROOT/build/bps_cli.exe"
if [ ! -f "$CLI" ]; then
    echo "bps_cli not found (build first) — cannot generate the shipped catalogs"
    echo "INSTALLER: FAIL seed"
    exit 1
fi
SEED_RUN="$ROOT/build/.seed-dump"
rm -rf "$SEED_RUN"
mkdir -p "$SEED_RUN"
# --keep-seed: the dump below rewrites seed-data/local/templates.json as the engine's EMPTY catalog; the curated
# one is put back right after it.
KEPT_TEMPLATES=""
if [ -n "$KEEP_SEED" ] && [ -f "$SEED_DIR/local/templates.json" ]; then
    KEPT_TEMPLATES="$SEED_RUN.templates.json"
    cp "$SEED_DIR/local/templates.json" "$KEPT_TEMPLATES"
fi
echo "== seeding catalogs from the engine (bps_cli --dump-catalogs) =="
if ! ( cd "$SEED_RUN" && PATH="$MINGW_BIN:$QT_BIN:$PATH" "$CLI" \
        --data "$(cygpath -m "$SEED_RUN")/data" \
        --dump-catalogs "$(cygpath -m "$SEED_DIR/local")" ); then
    echo "catalog dump FAILED"
    rm -rf "$SEED_RUN"
    echo "INSTALLER: FAIL seed"
    exit 1
fi
rm -rf "$SEED_RUN"
if [ -n "$KEPT_TEMPLATES" ]; then
    cp "$KEPT_TEMPLATES" "$SEED_DIR/local/templates.json"
    rm -f "$KEPT_TEMPLATES"
fi

if [ -n "$KEEP_SEED" ]; then
    # The seed folder is the source of truth: nothing is copied into it from this machine.
    echo "== --keep-seed: shipping installer/seed-data exactly as it is (settings, kernel, shows, Bibles, The Table, templates) =="
    for need in local/settings.json roaming/enginedata/kernel.json; do
        [ -f "$SEED_DIR/$need" ] || { echo "--keep-seed needs $SEED_DIR/$need"; echo "INSTALLER: FAIL seed"; exit 1; }
    done
    # WHAT WILL SHIP, by name and size — so the build log itself says whether the Table, the Bibles and the Shows are in.
    echo "  seed-data inventory:"
    for item in local/settings.json roaming/enginedata/kernel.json roaming/enginedata/bibles.json \
                local/the_table.json local/templates.json local/overlays.json; do
        if [ -f "$SEED_DIR/$item" ]; then
            echo "    $item  $(du -h "$SEED_DIR/$item" | cut -f1)"
        else
            echo "    $item  MISSING — a fresh install will not have it"
        fi
    done
    echo "    shows/  $(find "$SEED_DIR/shows" -type f 2>/dev/null | wc -l) file(s), $(du -sh "$SEED_DIR/shows" 2>/dev/null | cut -f1)"
    # The shipped baselines in the app payload are made from the seed folder's own files (path-stripping is idempotent).
    export BPS_SETTINGS_FILE="$SEED_DIR/local/settings.json"
    export BPS_KERNEL_FILE="$SEED_DIR/roaming/enginedata/kernel.json"
else
echo "== bundling this machine's configuration (settings + kernel) =="
# A development build runs against this checkout's dev-profile, so prefer that
# active profile when creating its installer. Otherwise the installer silently
# snapshots the separately installed app's older settings. Explicit environment
# overrides still take precedence for release/CI packaging.
DEV_PROFILE="$ROOT/dev-profile"
if [ -z "${BPS_SETTINGS_FILE:-}" ] && [ -f "$DEV_PROFILE/local/settings.json" ]; then
    export BPS_SETTINGS_FILE="$DEV_PROFILE/local/settings.json"
fi
if [ -z "${BPS_KERNEL_FILE:-}" ] && [ -f "$DEV_PROFILE/roaming/enginedata/kernel.json" ]; then
    export BPS_KERNEL_FILE="$DEV_PROFILE/roaming/enginedata/kernel.json"
fi
if ! "$NODE_BIN" "$ROOT/tools/make_seed_config.mjs"; then
    echo "INSTALLER: FAIL seed"
    exit 1
fi

# ---- 1c. SEED: this machine's Shows library, Bibles and The Table -----------
# installer/README.md's own framing: "your show files, sermon library, Bibles,
# settings... so nobody starts from an empty app" — but until now nothing
# actually copied the library/Bibles/Table content itself, only the catalogs
# and configuration above. A fresh install's Scripture and The Table tabs came
# up EMPTY (user report), because seed-data/local never had the_table.json
# and seed-data/roaming/enginedata never had bibles.json. Runs on EVERY
# release build — the content on whichever machine builds the release is what
# ships, not a one-off manual copy — and still only ever lands on a FRESH
# install (installer.iss's onlyifdoesntexist): an existing user's own shows,
# Bibles and Table are never touched.
echo "== bundling this machine's Shows library, Bibles and The Table =="
DOCS="$(cygpath -u "$(cygpath -F 0x05)")"         # Documents (OneDrive-redirect-safe)
ROAMING_SRC="$(cygpath -u "$APPDATA")/VGR/VGRPresenter"
LOCAL_SRC="$(cygpath -u "$LOCALAPPDATA")/bps"
if [ -d "$DEV_PROFILE/roaming" ] && \
        { [ -f "$DEV_PROFILE/roaming/enginedata/kernel.json" ] || [ -f "$DEV_PROFILE/roaming/enginedata/bibles.json" ]; }; then
    ROAMING_SRC="$DEV_PROFILE/roaming"
fi
if [ -f "$DEV_PROFILE/local/settings.json" ]; then
    LOCAL_SRC="$DEV_PROFILE/local"
fi

# Shows library (the song/sermon categories a show-list screenshot showed
# empty on a fresh install) -> its OWN seed path, not roaming/local:
# ShowService's default library lives in Documents\VGR Presenter\Shows (see
# its own header comment), a different folder than either of those two.
# .deleted is the library's own recycle bin — never starter content.
# VGR_LIBRARY_DIR is the app's own override (ShowService) — when the app here reads its shows from there, ship those.
SHOWS_SRC="${VGR_LIBRARY_DIR:-$DOCS/VGR Presenter/Shows}"
SHOWS_SRC="$(cygpath -u "$SHOWS_SRC" 2>/dev/null || echo "$SHOWS_SRC")"
if [ -d "$SHOWS_SRC" ]; then
    rm -rf "$SEED_DIR/shows"
    mkdir -p "$SEED_DIR/shows"
    # cp -r per top-level entry; a OneDrive "online-only" show is downloaded by the read itself. A copy that
    # fails must not pass silently — the installer would ship a library short of those shows.
    if ! find "$SHOWS_SRC" -mindepth 1 -maxdepth 1 ! -name '.deleted' -exec cp -r {} "$SEED_DIR/shows/" \; ; then
        echo "  WARNING: some shows could not be copied from $SHOWS_SRC (see the errors above)"
    fi
    SRC_SHOWS="$(find "$SHOWS_SRC" -type f -name '*.vgr' ! -path '*/.deleted/*' | wc -l)"
    SEED_SHOWS="$(find "$SEED_DIR/shows" -type f -name '*.vgr' | wc -l)"
    echo "  shows library: $SEED_SHOWS of $SRC_SHOWS show(s), $(du -sh "$SEED_DIR/shows" 2>/dev/null | cut -f1)  (from $SHOWS_SRC)"
    if [ "$SEED_SHOWS" -ne "$SRC_SHOWS" ]; then
        echo "  WARNING: $((SRC_SHOWS - SEED_SHOWS)) show(s) did not make it into installer/seed-data/shows"
    fi
else
    # Said out loud: this used to skip without a word, and the installer then shipped whatever an EARLIER build
    # left in seed-data/shows (or nothing at all).
    echo "  WARNING: no Shows library at $SHOWS_SRC — the installer ships $(find "$SEED_DIR/shows" -type f -name '*.vgr' 2>/dev/null | wc -l) show(s) left in installer/seed-data/shows by an earlier build"
    echo "           (set VGR_LIBRARY_DIR to the library folder the app uses, then build again)"
fi

# Bibles -> seed-data/roaming/enginedata (an existing seed path — kernel.json
# already lives there). bibles.userdata.json is personal marks/notes, not
# starter content, and is deliberately left out.
if [ -f "$ROAMING_SRC/enginedata/bibles.json" ]; then
    mkdir -p "$SEED_DIR/roaming/enginedata"
    cp "$ROAMING_SRC/enginedata/bibles.json" "$SEED_DIR/roaming/enginedata/bibles.json"
    echo "  bibles: $(du -sh "$SEED_DIR/roaming/enginedata/bibles.json" | cut -f1)"
fi

# The Table (sermon library) -> seed-data/local (an existing seed path).
# Only the live json + its converted-texts cache ship; the .bak* variants and
# the cache/backups/recovery folders are this machine's own safety nets, not
# content for a new user.
if [ -f "$LOCAL_SRC/the_table.json" ]; then
    cp "$LOCAL_SRC/the_table.json" "$SEED_DIR/local/the_table.json"
    rm -rf "$SEED_DIR/local/the_table_texts"
    if [ -d "$LOCAL_SRC/the_table_texts" ]; then
        cp -r "$LOCAL_SRC/the_table_texts" "$SEED_DIR/local/the_table_texts"
    fi
    echo "  the table: $(du -sh "$SEED_DIR/local/the_table.json" | cut -f1)"
fi

# The user's OWN templates -> seed-data/local (an existing seed path, same
# file name bps_cli --dump-catalogs would otherwise write). Templates ship
# EMPTY from the engine's own built-in catalog by design (see
# DesignCatalogs.hpp: "ships nothing: the user's own layouts and categories
# only") — unlike overlays, there is no shipped starter set to dump, so the
# only way a fresh install gets any templates at all is bundling the
# operator's own live file, same as The Table above. This DOES carry
# whatever font names the templates reference (the exact risk
# SeedStoreJson's header comment warns about for the built-in catalogs) —
# deliberately accepted here per an explicit user call, not the accidental
# machine-fonts leak that comment describes. A font genuinely MISSING on a
# recipient's machine just falls back to a default font; it does not break
# anything.
if [ -f "$LOCAL_SRC/templates.json" ]; then
    cp "$LOCAL_SRC/templates.json" "$SEED_DIR/local/templates.json"
    echo "  templates: $(du -sh "$SEED_DIR/local/templates.json" | cut -f1)"
fi

fi   # end of the "snapshot this machine" half (skipped by --keep-seed)

# ---- 1d. DEBUG LOGGING FLAG ---------------------------------------------------------------------------------
# A build that goes to another computer for testing runs in DEBUG LOGGING by default: assets/debug-logging.flag
# next to the exe turns the app's deployment mode off (qml/services/include/services/DeploymentMode.h), so
# engine.log comes back complete — picks, timings, stall stacks, every warning — with no environment variable
# to set on the other machine. --quiet ships the shipped-app behaviour instead (warnings and errors only).
mkdir -p "$DIST/assets"
if [ -n "$QUIET_BUILD" ]; then
    rm -f "$DIST/assets/debug-logging.flag"
    echo "== --quiet: shipping deployment mode (the log keeps warnings and errors only) =="
else
    echo "debug logging build $(date '+%Y-%m-%d %H:%M')" > "$DIST/assets/debug-logging.flag"
    echo "== DEBUG LOGGING build: engine.log will carry everything (use --quiet for the shipped-app behaviour) =="
fi

# ---- 2. clean transient state the smoke test wrote into dist/ ----------------
rm -rf "$DIST/logs" "$DIST/enginedata" "$DIST/crashes"

# ---- 3. compile the installer -------------------------------------------------
# TOTAL FILE COUNT, counted before ISCC starts — the compiler packages exactly
# the deployed tree at $DIST, so this is the denominator the live progress
# line below divides against (not an ISCC-reported total; it never prints one).
TOTAL_FILES="$(find "$DIST" -type f | wc -l)"
echo "== compiling installer (Inno Setup, $TOTAL_FILES files to package) =="
# MSYS2_ARG_CONV_EXCL: without it bash rewrites the /D define into a Windows
# path and ISCC sees "more than one script filename".
# Streamed through `tee`, not silently redirected: ISCC's own per-file compile/
# compress lines (this is the slowest step — LZMA2 solid-compressing the whole
# deployed app) now print live instead of the terminal sitting blank until it
# either finishes or fails (user report: "so I can [tell] if it's moving").
# `set -euo pipefail` (top of file) makes `if !` see ISCC's own exit code, not
# tee's/awk's, so a real failure still trips this branch — awk and tee reading/
# writing plain text essentially never fail on their own, so the rightmost
# non-zero status pipefail reports is still ISCC's.
#
# PERCENT PROGRESS, not just the raw per-file lines (user call: "show it...
# how many percent it does"): ISCC itself never prints a percentage, only one
# line per file as it compresses it — each line in this build's own output
# that IS a packaged file starts with a drive letter and a colon (an absolute
# Windows path), which is enough to count against TOTAL_FILES without needing
# to match the backslash that follows it too (backslash-in-regex is exactly
# what broke on the first attempt here — verified live, re-tested after the
# fix: `echo 'C:\fake\file.dll' | gawk '{ if ($0 ~ /^[A-Za-z]:/) print "MATCH" }'`
# matches, and a plain status line like "Reading script file..." correctly
# does not). This is a count of lines that LOOK like a packaged file, not a
# byte-accurate progress bar — LZMA2's compression ratio varies per file, so
# the percentage can run a little ahead of or behind the real work, but it is
# the same kind of estimate a package manager's "file N of M" counter gives,
# and it is the only signal ISCC's own output offers. Printed every 5
# percentage points (not every file) so a fast run of small files does not
# flood the terminal between the per-file lines tee is already printing.
if ! MSYS2_ARG_CONV_EXCL="*" "$ISCC" "/DAPP_VERSION=$VER" "$(cygpath -w "$ROOT/tools/installer.iss")" \
        2>&1 | awk -v total="$TOTAL_FILES" '
            {
                print
                fflush()
                if ($0 ~ /^[A-Za-z]:/) {
                    count++
                    if (total > 0) {
                        pct = int(count * 100 / total)
                        if (pct > lastPct && pct % 5 == 0) {
                            printf("    [installer progress] %d%% (%d/%d files packaged)\n", pct, count, total) > "/dev/stderr"
                            fflush("/dev/stderr")
                            lastPct = pct
                        }
                    }
                }
            }
        ' | tee /tmp/iscc.log; then
    echo "ISCC FAILED:"
    tail -25 /tmp/iscc.log
    echo "INSTALLER: FAIL compile"
    exit 1
fi

SETUP="$ROOT/dist/VGRPresenter-Setup-$VER.exe"
if [ ! -f "$SETUP" ]; then
    echo "INSTALLER: FAIL compile (setup exe not produced)"
    exit 1
fi

SIZE_MB="$(( $(stat -c%s "$SETUP") / 1024 / 1024 ))"
echo "installer OK: dist/VGRPresenter-Setup-$VER.exe (${SIZE_MB} MB)"
# WHAT THE SETUP ACTUALLY CARRIES, read back from the compiler's own log (one "Compressing:" line per packed file):
# the Shows library is the part a fresh install has most often come up without.
PACKED_SHOWS="$(grep -ci 'seed-data.shows.*\.vgr$' /tmp/iscc.log || true)"
SEED_SHOWS_NOW="$(find "$SEED_DIR/shows" -type f -name '*.vgr' 2>/dev/null | wc -l)"
echo "  shows packed: $PACKED_SHOWS (installer/seed-data/shows holds $SEED_SHOWS_NOW) -> {userdocs}\\VGR Presenter\\Shows, per user"
if [ "$PACKED_SHOWS" -ne "$SEED_SHOWS_NOW" ]; then
    echo "  WARNING: the installer carries $PACKED_SHOWS of the $SEED_SHOWS_NOW show(s) in installer/seed-data/shows"
fi
echo "  zip (bonus artifact): dist/VGRPresenter-win64.zip"
echo "INSTALLER: PASS"
