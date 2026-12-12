#!/bin/bash
# Dev loop: build → stop the running Crabs → launch the fresh build
#   scripts/dev.sh           normal (shows your real sessions)
#   scripts/dev.sh --demo    also spawn 5 fake Clawds cycling through every state
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
pkill -x Crabs 2>/dev/null && sleep 0.5 || true
open build/Crabs.app --args "$@"
echo "▶ running build/Crabs.app $* (look for the Clawd in the menu bar)"
