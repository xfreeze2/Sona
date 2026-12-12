#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -x build/Sona.app/Contents/MacOS/Sona ]]; then
    bash Scripts/build.sh
fi
exec /usr/bin/open build/Sona.app
