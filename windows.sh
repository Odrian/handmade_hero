#!/usr/bin/env bash
set -euo pipefail

SOURCE_NAME="engine"
CX_BIN="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin"
DEST="$HOME/Library/Application Support/CrossOver/Bottles/Steam/drive_c/engine"

cleanup() {
  local exit_code=$?
  trap - EXIT INT TERM

  if [[ -n "${wine_pid:-}" ]]; then
    local pids
    pids="$({ ps -axo pid=,args= | awk '/C:\\engine\\engine\.exe([[:space:]]|$)/ && $0 !~ /winewrapper\.exe/ { print $1 }'; } || true)"

    if [[ -n "$pids" ]]; then
      kill $pids 2>/dev/null || true
      sleep 0.2
      kill -9 $pids 2>/dev/null || true
    fi
  fi

  exit "$exit_code"
}
trap cleanup EXIT INT TERM

echo "==> build"
zig build -Dtarget=x86_64-windows -Doptimize=Debug --summary none

mkdir -p "$DEST"

cp "zig-out/bin/$SOURCE_NAME.exe" "$DEST/engine.exe"
cp "zig-out/bin/$SOURCE_NAME.pdb" "$DEST/engine.pdb" 2>/dev/null || true

echo "==> run"
MVK_CONFIG_LOG_LEVEL=1 "$CX_BIN/wine" \
  --bottle Steam \
  --workdir "$DEST" \
  "$DEST/engine.exe" &
#  --debugmsg +seh,+tid,+module \
wine_pid=$!
wait "$wine_pid"
