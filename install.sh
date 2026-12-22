#!/bin/bash
# Install Crabs:
#   - Crabs.app → ~/Applications (uses ./Crabs.app from a release zip, otherwise builds from source)
#   - hooks     → ~/.claude/crabs/bin/
#   - adds hook entries for Claude Code, and for Codex / Grok / Antigravity CLI if you have them
#     (hooks/setup.sh; config files are backed up first and your other hooks are left untouched)
set -euo pipefail
cd "$(dirname "$0")"

BIN="$HOME/.claude/crabs/bin"

command -v jq >/dev/null || { echo "jq is required (built into macOS 15+; otherwise: brew install jq)" >&2; exit 1; }

if [ -d Crabs.app ]; then
  SRC=Crabs.app                       # release zip
  xattr -dr com.apple.quarantine "$SRC" 2>/dev/null || true
else
  scripts/build.sh
  SRC=build/Crabs.app
fi

mkdir -p "$HOME/Applications" "$BIN"
pkill -x Crabs 2>/dev/null || true
rm -rf "$HOME/Applications/Crabs.app"
cp -R "$SRC" "$HOME/Applications/Crabs.app"
install -m 755 hooks/crab-hook.sh hooks/crab-usage.sh "$BIN/"

hooks/setup.sh add

open -g "$HOME/Applications/Crabs.app"
echo "✅ Installed. Every Claude Code session now gets a Clawd at the edge of your screen."
[ -d "$HOME/.codex" ] && echo "   Codex: run /hooks inside Codex once and trust the Crabs hooks — Codex ignores new hooks until you do."
echo "   The first click asks for permission to control your terminal — allow it so Clawd can jump to the tab."
