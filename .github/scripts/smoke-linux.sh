#!/usr/bin/env bash
# Run under xvfb-run with the packaged executable as the first argument.
set -euo pipefail
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
home=$(mktemp -d)
export HOME="$home" XDG_CONFIG_HOME="$home/config" XDG_DATA_HOME="$home/data" XDG_CACHE_HOME="$home/cache"
"$1" > "$home/app.log" 2>&1 &
pid=$!
cleanup() {
  kill "$pid" 2>/dev/null || true
  wait "$pid" || true
  cat "$home/app.log"
  rm -rf -- "$home"
}
trap cleanup EXIT
for _ in {1..25}; do
  kill -0 "$pid"
  if xwininfo -root -tree | grep -i 'Manu Anime'; then
    sleep 2
    kill -0 "$pid"
    if grep -E 'Unhandled Exception|Failed to load|ERROR:flutter' "$home/app.log"; then exit 1; fi
    exit 0
  fi
  sleep 1
done
echo 'No se abrió la ventana de Manu Anime' >&2
exit 1
