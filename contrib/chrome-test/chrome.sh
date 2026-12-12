#!/bin/sh

# Restore the library search path before launching Chrome from PyInstaller.
if [ "${LD_LIBRARY_PATH_ORIG+x}" = x ]; then
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH_ORIG}"
else
    unset LD_LIBRARY_PATH
fi

exec /usr/bin/google-chrome-stable "$@"
