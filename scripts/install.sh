#!/usr/bin/env bash
#
# install.sh — puts dist/chimeraNODE.app in /Applications (replacing an older copy, after
# quitting it) and links the chimeranode command into ~/.local/bin. Builds first if needed.
#
#   scripts/build-app.sh && scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

[ -d dist/chimeraNODE.app ] || scripts/build-app.sh

if pgrep -xq chimeraNODE; then
	osascript -e 'tell application id "engineering.chimera.node" to quit' >/dev/null 2>&1 || pkill -x chimeraNODE || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq chimeraNODE || break; sleep 0.5; done
fi

rm -rf /Applications/chimeraNODE.app
ditto dist/chimeraNODE.app /Applications/chimeraNODE.app
codesign --verify --strict /Applications/chimeraNODE.app

mkdir -p "$HOME/.local/bin"
ln -sf /Applications/chimeraNODE.app/Contents/Helpers/chimeranode "$HOME/.local/bin/chimeranode"

open /Applications/chimeraNODE.app
echo "installed /Applications/chimeraNODE.app and ~/.local/bin/chimeranode"
