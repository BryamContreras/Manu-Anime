#!/usr/bin/env bash
set -euo pipefail

source_app="$1"
version="$2"
artifacts="$3"
entitlements="macos/Runner/Release.entitlements"

plutil -lint "$source_app/Contents/Info.plist"
workspace=$(mktemp -d)
trap 'rm -rf -- "$workspace"' EXIT

# Flutter produces a universal application. Keep only the requested slice in
# each executable and framework before re-signing the copied application.
for cpu in x86_64 arm64; do
  app="$workspace/$cpu/Manu Anime.app"
  ditto "$source_app" "$app"
  while IFS= read -r -d '' binary; do
    if [[ $(file -b "$binary") != *Mach-O* ]]; then
      continue
    fi
    if [[ $(lipo -archs "$binary") != "$cpu" ]]; then
      thin="$workspace/thin"
      lipo "$binary" -thin "$cpu" -output "$thin"
      cat "$thin" > "$binary"
    fi
    test "$(lipo -archs "$binary")" = "$cpu"
  done < <(find "$app/Contents" -type f -print0)

  codesign --force --deep --sign - --entitlements "$entitlements" "$app"
  codesign --verify --deep --strict "$app"

  pkg="$artifacts/Manu-Anime-$version-macOS-$cpu.pkg"
  pkgbuild --component "$app" --install-location /Applications "$pkg"
  expanded="$workspace/expanded-$cpu"
  pkgutil --expand-full "$pkg" "$expanded"
  grep -F 'install-location="/Applications"' "$expanded/PackageInfo"

  installed="$expanded/Payload/Manu Anime.app"
  codesign --verify --deep --strict "$installed"
  for executable in 'MacOS/Manu Anime' \
    'Frameworks/App.framework/App' 'Frameworks/FlutterMacOS.framework/FlutterMacOS' \
    'Frameworks/Mpv.framework/Mpv'; do
    test "$(lipo -archs "$installed/Contents/$executable")" = "$cpu"
  done
  echo "$pkg incluye exclusivamente $cpu"
done
