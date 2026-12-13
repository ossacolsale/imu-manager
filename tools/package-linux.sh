#!/usr/bin/env bash
set -euo pipefail

bundle=${1:?Indica il bundle Linux}
version=${2:?Indica la versione}
root=$(cd "$(dirname "$0")/.." && pwd)
prefix=imu-manager-linux-x64
cp "$root/tools/release-linux.txt" "$bundle/AVVIO.txt"
cp -r "$root/docs/F24-ATTRIBUTION.md" "$root/docs/licenses" "$bundle/"
tar -czf "$prefix.tar.gz" -C "$bundle" .
cat "$root/tools/linux-installer.sh" "$prefix.tar.gz" > "$prefix.run"
chmod +x "$prefix.run"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
install -d "$stage/DEBIAN" "$stage/opt/imu-manager" "$stage/usr/bin" \
  "$stage/usr/share/applications" "$stage/usr/share/pixmaps"
cp -a "$bundle/." "$stage/opt/imu-manager/"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: imu-manager
Version: $version
Section: utils
Priority: optional
Architecture: amd64
Maintainer: IMU Manager <https://github.com/ossacolsale/imu-manager>
Depends: libc6 (>= 2.36), libgtk-3-0, libstdc++6, libsecret-1-0
Homepage: https://github.com/ossacolsale/imu-manager
Description: Gestione degli immobili e calcolo IMU
 Calcolo, archivio locale e generazione dei documenti F24.
CONTROL
cat > "$stage/usr/bin/imu-manager" <<'LAUNCHER'
#!/bin/sh
exec /opt/imu-manager/imu_manager "$@"
LAUNCHER
chmod 755 "$stage/usr/bin/imu-manager"
cat > "$stage/usr/share/applications/org.ossacolsale.imu_manager.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=IMU Manager
Exec=imu-manager
Icon=imu-manager
Categories=Office;
Terminal=false
DESKTOP
install -m 644 "$root/app/assets/brand/symbol.png" "$stage/usr/share/pixmaps/imu-manager.png"
dpkg-deb --root-owner-group --build "$stage" "$prefix.deb"
for asset in "$prefix".{tar.gz,run,deb}; do
  sha256sum "$asset" > "$asset.sha256"
done
