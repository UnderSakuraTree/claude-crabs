#!/bin/bash
# Uninstall Crabs: removes only Crabs' own hook entries (other hooks stay), the app, its state and the local signing identity.
set -euo pipefail
SETTINGS="$HOME/.claude/settings.json"
HOOK="$HOME/.claude/crabs/bin/crab-hook.sh"
pkill -x Crabs 2>/dev/null || true
if [ -f "$SETTINGS" ]; then
  cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
  tmp=$(mktemp)
  jq --arg cmd "$HOOK" '
    if .hooks then
      .hooks |= (with_entries(.value |= map(select(any(.hooks[]?; .command == $cmd) | not)))
                 | with_entries(select(.value | length > 0)))
    else . end' "$SETTINGS" >"$tmp" && mv "$tmp" "$SETTINGS"
fi
rm -rf "$HOME/Applications/Crabs.app" "$HOME/.claude/crabs"
# Local signing identity created by scripts/setup-signing.sh (if any)
security delete-identity -c "Crabs Local Signing" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
echo "Crabs uninstalled."
