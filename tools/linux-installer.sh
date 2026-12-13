#!/bin/sh
set -eu

case ${1:-} in
  --help)
    printf '%s\n' 'Installa IMU Manager nel menu applicazioni e in ~/.local/opt/imu-manager.'
    exit 0
    ;;
  '') ;;
  *) exit 2 ;;
esac
[ "$(id -u)" -ne 0 ] || {
  echo 'Esegui questo installer con il tuo utente, senza sudo.' >&2
  exit 1
}
dest="$HOME/.local/opt/imu-manager"
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$(dirname "$dest")" "$apps"
if [ -e "$dest" ] && [ ! -f "$dest/.imu-manager-install" ]; then
  echo "La cartella $dest è già utilizzata." >&2
  exit 1
fi
stage=$(mktemp -d "$(dirname "$dest")/.imu-manager.XXXXXX")
trap 'rm -rf "$stage"' EXIT
payload=$(awk '/^__IMU_PAYLOAD__$/{print NR+1; exit}' "$0")
tail -n +"$payload" "$0" | tar -xz -C "$stage"
test -x "$stage/imu_manager"
touch "$stage/.imu-manager-install"
mkdir "$stage/new"
# Keep the old directory available until the replacement has been moved.
mv "$stage"/.imu-manager-install "$stage"/AVVIO.txt "$stage"/F24-ATTRIBUTION.md \
  "$stage"/licenses "$stage"/data "$stage"/lib "$stage"/imu_manager "$stage"/new/
if [ -e "$dest" ]; then
  mv "$dest" "$stage/old"
fi
if ! mv "$stage/new" "$dest"; then
  if [ -e "$stage/old" ]; then mv "$stage/old" "$dest"; fi
  exit 1
fi
escaped=$(printf '%s' "$dest/imu_manager" | sed 's/[%]/&&/g; s/[\\"$`]/\\\\&/g')
cat > "$apps/org.ossacolsale.imu_manager.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=IMU Manager
Exec="$escaped"
Icon=$dest/data/flutter_assets/assets/brand/symbol.png
Categories=Office;
Terminal=false
DESKTOP
printf 'IMU Manager è disponibile nel menu applicazioni.\n'
exit 0
__IMU_PAYLOAD__
