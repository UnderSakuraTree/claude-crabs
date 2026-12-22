#!/bin/bash
# Uninstall Crabs: removes only Crabs' own hook entries (other hooks stay), the app, its state and the local signing identity.
set -euo pipefail
cd "$(dirname "$0")"
pkill -x Crabs 2>/dev/null || true
hooks/setup.sh remove
rm -rf "$HOME/Applications/Crabs.app" "$HOME/.claude/crabs"
# Local signing identity created by scripts/setup-signing.sh (if any)
security delete-identity -c "Crabs Local Signing" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
echo "Crabs uninstalled."
