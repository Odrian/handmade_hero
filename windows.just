set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --justfile windows.just --list

source_name := "engine"
cx_bin := "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin"
dest := env_var("HOME") + "/Library/Application Support/CrossOver/Bottles/Steam/drive_c/engine"

build:
    @echo "==> build"
    zig build -Dtarget=x86_64-windows -Doptimize=Debug --summary none

copy-build:
    mkdir -p '{{dest}}'
    @echo "==> copy"
    cp zig-out/bin/* '{{dest}}/'

hotreload: build copy-build

run: build copy-build
    #!/usr/bin/env bash
    set -euo pipefail

    cleanup() {
      local exit_code=$?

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

    echo "==> run"
    MVK_CONFIG_LOG_LEVEL=1 '{{cx_bin}}/wine' \
      --bottle Steam \
      --workdir '{{dest}}' \
      '{{dest}}/{{source_name}}.exe' &
    wine_pid=$!
    wait "$wine_pid"
