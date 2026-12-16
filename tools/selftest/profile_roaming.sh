#!/usr/bin/env bash
# Sourced by the self-test scripts: sets PROFILE_ROAMING to the roaming half of the profile the app under test
# writes (its crash log, its engine store), by the app's own rule (main.cpp selectProfile):
#   1. VGR_PROFILE_DIR, when it is set and not empty — <dir>/roaming;
#   2. a development build (no assets/settings.shipped.json beside the exe) — <repo>/dev-profile/roaming;
#   3. an installed app — %APPDATA%/VGR/VGRPresenter (QStandardPaths AppDataLocation).
# Expects ROOT (the repo) and BUILD (the folder holding the exe) to be set.
if [ -n "${VGR_PROFILE_DIR:-}" ]; then
    PROFILE_ROAMING="$(cygpath -u "$VGR_PROFILE_DIR" 2>/dev/null || echo "$VGR_PROFILE_DIR")/roaming"
elif [ ! -f "$BUILD/assets/settings.shipped.json" ]; then
    PROFILE_ROAMING="$ROOT/dev-profile/roaming"
else
    PROFILE_ROAMING="${APPDATA:-$HOME/AppData/Roaming}/VGR/VGRPresenter"
fi
