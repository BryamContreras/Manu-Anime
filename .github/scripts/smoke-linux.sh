#!/usr/bin/env bash
# Run under Xvfb. D-Bus and its services must inherit the same private home.
set -euo pipefail
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
if [[ ${2:-} != --session ]]; then
  home=$(mktemp -d)
  trap 'rm -rf -- "$home"' EXIT
  export HOME="$home" XDG_CONFIG_HOME="$home/config" XDG_DATA_HOME="$home/data" XDG_CACHE_HOME="$home/cache"
  export XDG_RUNTIME_DIR="$home/run"
  unset GNOME_KEYRING_CONTROL
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  if [[ -z ${DISPLAY:-} ]]; then
    export DISPLAY=:99
    Xvfb "$DISPLAY" -screen 0 1366x768x24 -nolisten tcp &
    display_pid=$!
    trap 'kill "$display_pid" 2>/dev/null || true; rm -rf -- "$home"' EXIT
    sleep 2
  fi
  dbus-run-session -- bash "$0" "$1" --session
  exit
fi
home=$HOME
printf '%s' "$RANDOM-$RANDOM" | gnome-keyring-daemon --foreground --unlock --components=secrets &
keyring=$!
gdbus wait --session --timeout 10 org.freedesktop.secrets
printf '%s' 'test' | timeout 10 secret-tool store --label='Manu Anime CI' app manu-anime-ci
test "$(timeout 10 secret-tool lookup app manu-anime-ci)" = test
secret-tool clear app manu-anime-ci
"$1" > "$home/app.log" 2>&1 &
pid=$!
cleanup() {
  kill "$pid" 2>/dev/null || true
  wait "$pid" || true
  cat "$home/app.log"
  kill "$keyring" 2>/dev/null || true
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
