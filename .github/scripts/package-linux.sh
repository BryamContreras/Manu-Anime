#!/usr/bin/env bash
set -euo pipefail

version=$(awk '/^version: / { sub(/\+.*/, "", $2); print $2; exit }' pubspec.yaml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
bundle=build/linux/x64/release/bundle
test -x "$bundle/manu_anime"
out="$PWD/build/linux-artifacts"
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
root="$stage/root"
app="$root/usr/lib/manu-anime"
appid=app.manuanime.manu_anime
mkdir -p "$app" "$root/usr/bin" "$root/usr/share/applications"
cp -a "$bundle/." "$app/"
ln -s ../lib/manu-anime/manu_anime "$root/usr/bin/manu-anime"
# Flutter plugin RUNPATHs may otherwise point into the build machine's cache.
for plugin in "$app"/lib/*_plugin.so; do
  patchelf --set-rpath '$ORIGIN' "$plugin"
done
ldd "$app/manu_anime" > "$stage/linked"
if grep 'not found' "$stage/linked"; then exit 1; fi
grep -q 'libmpv.so.2' "$stage/linked"
install -Dm644 assets/art/app_logo.png "$root/usr/share/icons/hicolor/256x256/apps/$appid.png"
desktop="$root/usr/share/applications/$appid.desktop"
cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Manu Anime
Exec=manu-anime
Icon=$appid
StartupWMClass=App.manuanime.manu_anime
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
desktop-file-validate "$desktop"

spec="$stage/manu-anime.spec"
cat > "$spec" <<'SPEC'
%global debug_package %{nil}
%global __os_install_post %{nil}
Name: manu-anime
Version: %{app_version}
Release: 1
Summary: Manu Anime desktop player
License: LicenseRef-Manu-Anime
ExclusiveArch: x86_64
Requires: gtk3, mpv-libs, libsecret, libepoxy, libstdc++, xdg-utils
Recommends: gnome-keyring
AutoReqProv: no

%description
Catalog, offline playback and synchronized viewing rooms for Manu Anime.

%install
mkdir -p "%{buildroot}"
cp -a "%{staging}/usr" "%{buildroot}/"

%files
/usr/bin/manu-anime
/usr/lib/manu-anime
/usr/share/applications/*.desktop
/usr/share/icons/hicolor/256x256/apps/*.png
SPEC
mkdir -p "$stage/rpmdb"
rpm --dbpath "$stage/rpmdb" --initdb
rpmbuild -bb --quiet --define "_dbpath $stage/rpmdb" --define "_topdir $stage/rpm" --define "staging $root" \
  --define "app_version $version" "$spec"
rpmfile="$out/Manu-Anime-$version-x86_64.rpm"
cp "$stage/rpm/RPMS/x86_64/manu-anime-$version-1.x86_64.rpm" "$rpmfile"
rpm --dbpath "$stage/rpmdb" -K "$rpmfile"
rpm --dbpath "$stage/rpmdb" -qlp "$rpmfile" > "$stage/files"
grep -qx '/usr/lib/manu-anime/lib/libapp.so' "$stage/files"

mkdir -p "$root/DEBIAN"
cat > "$root/DEBIAN/control" <<EOF
Package: manu-anime
Version: $version
Architecture: amd64
Section: video
Priority: optional
Maintainer: Manu Anime <noreply@users.noreply.github.com>
Depends: libgtk-3-0, libmpv2, libsecret-1-0, libepoxy0, libstdc++6, xdg-utils
Recommends: gnome-keyring
Description: Manu Anime desktop player with synchronized viewing rooms
EOF
debfile="$out/Manu-Anime-$version-amd64.deb"
dpkg-deb --root-owner-group --build "$root" "$debfile"
dpkg-deb --info "$debfile"
dpkg-deb --extract "$debfile" "$stage/installed"
test -x "$stage/installed/usr/bin/manu-anime"
test -f "$stage/installed/usr/lib/manu-anime/lib/libapp.so"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "version=$version" >> "$GITHUB_OUTPUT"
fi
