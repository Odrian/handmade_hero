#!/usr/bin/env bash
set -euo pipefail

SOURCE_NAME="engine"
CX_BIN="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin"
DEST="$HOME/Library/Application Support/CrossOver/Bottles/Steam/drive_c/engine"

echo "==> build"
zig build -Dtarget=x86_64-windows -Doptimize=Debug

mkdir -p "$DEST"

cp "zig-out/bin/$SOURCE_NAME.exe" "$DEST/engine.exe"
cp "zig-out/bin/$SOURCE_NAME.pdb" "$DEST/engine.pdb" 2>/dev/null || true

echo "==> run"
MVK_CONFIG_LOG_LEVEL=1 "$CX_BIN/wine" \
  --bottle Steam \
  --workdir "$DEST" \
  "$DEST/engine.exe"
#  --debugmsg +seh,+tid,+module \

