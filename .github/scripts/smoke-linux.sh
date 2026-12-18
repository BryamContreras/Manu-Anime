#!/usr/bin/env bash
# Run in a dedicated D-Bus session under Xvfb, with a disposable keyring.
set -euo pipefail
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
home=$(mktemp -d)
export HOME="$home" XDG_CONFIG_HOME="$home/config" XDG_DATA_HOME="$home/data" XDG_CACHE_HOME="$home/cache"
export XDG_RUNTIME_DIR="$home/run"
mkdir -m 700 "$XDG_RUNTIME_DIR"
printf '%s' "$RANDOM-$RANDOM" | gnome-keyring-daemon --unlock --components=secrets
printf '%s' 'test' | timeout 10 secret-tool store --label='Manu Anime CI' app manu-anime-ci
test "$(timeout 10 secret-tool lookup app manu-anime-ci)" = test
secret-tool clear app manu-anime-ci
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
    if grep -E 'Unhandled Exception|Failed to load|ERROR:flutter|libsecret_error:' "$home/app.log"; then exit 1; fi
    exit 0
  fi
  sleep 1
done
echo 'No se abrió la ventana de Manu Anime' >&2
exit 1
