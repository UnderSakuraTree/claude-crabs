#!/bin/bash
# Build build/Crabs.app
#   UNIVERSAL=1 scripts/build.sh   → arm64 + x86_64 universal binary (used for releases)
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Crabs.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp app/Info.plist "$APP/Contents/Info.plist"
cp -R app/Resources/clawd "$APP/Contents/Resources/clawd"
cp -R app/Resources/pets "$APP/Contents/Resources/pets"

compile() {  # compile <arch> <output>
  swiftc -O -swift-version 5 -target "$1-apple-macos13.0" -o "$2" app/Sources/*.swift
}
if [ "${UNIVERSAL:-0}" = 1 ]; then
  TMP=$(mktemp -d)
  compile arm64 "$TMP/arm64"
  compile x86_64 "$TMP/x86_64"
  lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$APP/Contents/MacOS/Crabs"
  rm -rf "$TMP"
else
  compile "$(uname -m)" "$APP/Contents/MacOS/Crabs"
fi

# App icon from the static Clawd sprite
ICONSET=$(mktemp -d)/AppIcon.iconset
"$APP/Contents/MacOS/Crabs" --make-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

# Signing: use the local "Crabs Local Signing" identity if present (see scripts/setup-signing.sh) so the
# signature — and macOS permissions such as "control iTerm2" — survive rebuilds; otherwise sign ad-hoc.
IDENTITY=$(security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null \
  | awk '/"Crabs Local Signing"/ {print $2; exit}')
if [ -n "$IDENTITY" ] && [ "${ADHOC:-0}" != 1 ]; then
  codesign --force --sign "$IDENTITY" "$APP" >/dev/null 2>&1
  echo "signed with Crabs Local Signing"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "signed ad-hoc"
fi
echo "built $APP"
