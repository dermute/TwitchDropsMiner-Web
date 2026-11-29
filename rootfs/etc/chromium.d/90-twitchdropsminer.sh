#!/bin/sh
# Sourced by Chromium's package launcher.

# PyInstaller prepends the miner's bundled libraries to LD_LIBRARY_PATH.
if [ "${LD_LIBRARY_PATH_ORIG+x}" = x ]; then
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH_ORIG}"
else
    unset LD_LIBRARY_PATH
fi

if ! unshare --user --pid --net --fork -- true >/dev/null 2>&1; then
    echo "Chromium sandbox namespaces are unavailable. Using container isolation for Twitch sign-in." >&2
    CHROMIUM_FLAGS="${CHROMIUM_FLAGS:-} --no-sandbox"
fi
