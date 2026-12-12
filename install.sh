#!/bin/bash
# Install Crabs:
#   - Crabs.app → ~/Applications (uses ./Crabs.app from a release zip, otherwise builds from source)
#   - hook      → ~/.claude/crabs/bin/crab-hook.sh
#   - appends hook entries to ~/.claude/settings.json (backed up first; your other hooks are left untouched)
set -euo pipefail
cd "$(dirname "$0")"

SETTINGS="$HOME/.claude/settings.json"
HOOK="$HOME/.claude/crabs/bin/crab-hook.sh"
EVENTS=(SessionStart UserPromptSubmit PreToolUse PostToolUse PostToolUseFailure PermissionRequest Notification
        Stop StopFailure SessionEnd SubagentStart SubagentStop PreCompact PostCompact Elicitation)

command -v jq >/dev/null || { echo "jq is required (built into macOS 15+; otherwise: brew install jq)" >&2; exit 1; }

if [ -d Crabs.app ]; then
  SRC=Crabs.app                       # release zip
  xattr -dr com.apple.quarantine "$SRC" 2>/dev/null || true
else
  scripts/build.sh
  SRC=build/Crabs.app
fi

mkdir -p "$HOME/Applications" "$(dirname "$HOOK")"
pkill -x Crabs 2>/dev/null || true
rm -rf "$HOME/Applications/Crabs.app"
cp -R "$SRC" "$HOME/Applications/Crabs.app"
install -m 755 hooks/crab-hook.sh "$HOOK"

mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] || echo '{}' >"$SETTINGS"
cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
events_json=$(printf '%s\n' "${EVENTS[@]}" | jq -R . | jq -s .)
tmp=$(mktemp)
jq --arg cmd "$HOOK" --argjson evs "$events_json" '
  .hooks //= {}
  | reduce $evs[] as $e (.;
      if any(.hooks[$e][]?.hooks[]?; .command == $cmd) then .
      else .hooks[$e] = ((.hooks[$e] // []) + [{hooks: [{type: "command", command: $cmd, timeout: 5}]}]) end)
' "$SETTINGS" >"$tmp" && mv "$tmp" "$SETTINGS"

open -g "$HOME/Applications/Crabs.app"
echo "✅ Installed. Every Claude Code session now gets a Clawd at the edge of your screen."
echo "   The first click asks for permission to control iTerm2 — allow it so Clawd can jump to the tab."
