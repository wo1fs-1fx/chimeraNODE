#!/usr/bin/env bash
#
# build-app.sh — builds dist/chimeraNODE.app (native, no web view) with the chimeranode
# command-line tool inside it at Contents/Helpers/chimeranode.
#
#   scripts/build-app.sh            release build
#   CONFIG=debug scripts/build-app.sh
#
# Needs the Xcode Command Line Tools (swift, codesign). Signs ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
CONFIG="${CONFIG:-release}"

swift build -c "$CONFIG" --product ChimeraNodeApp
swift build -c "$CONFIG" --product chimeranode
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP="dist/chimeraNODE.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/ChimeraNodeApp" "$APP/Contents/MacOS/chimeraNODE"
cp "$BIN/chimeranode" "$APP/Contents/Helpers/chimeranode"
sed "s/@VERSION@/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/AppIcon.icns Resources/Archivo.ttf Resources/Archivo-OFL.txt "$APP/Contents/Resources/"
cp README.md AGENTS.md "$APP/Contents/Resources/"

codesign --force --sign - --identifier engineering.chimera.node.cli "$APP/Contents/Helpers/chimeranode"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "built $APP ($VERSION)"
