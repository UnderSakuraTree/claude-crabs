#!/bin/bash
# Build a release zip: dist/Crabs-<version>.zip (universal binary, ad-hoc signed)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' app/Info.plist)
UNIVERSAL=1 ADHOC=1 scripts/build.sh
STAGE=$(mktemp -d)/Crabs-$VERSION
mkdir -p "$STAGE/hooks"
cp -R build/Crabs.app "$STAGE/"
cp install.sh uninstall.sh README.md README.zh-CN.md LICENSE "$STAGE/"
cp hooks/crab-hook.sh "$STAGE/hooks/"
mkdir -p dist
rm -f "dist/Crabs-$VERSION.zip"
(cd "$(dirname "$STAGE")" && ditto -c -k --keepParent "Crabs-$VERSION" "$OLDPWD/dist/Crabs-$VERSION.zip")
rm -rf "$(dirname "$STAGE")"
echo "dist/Crabs-$VERSION.zip"
