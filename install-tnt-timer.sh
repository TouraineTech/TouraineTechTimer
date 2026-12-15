#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "Erreur ligne $LINENO" >&2' ERR
if (( EUID != 0 )); then echo "Lancer avec sudo"; exit 1; fi
NAME=${1:-TNTTimer1}
URL=${2:-https://admin.touraine.tech/public/timer}
USER_NAME=${TNT_USER:-tourainetech}
[[ $NAME =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || { echo 'Nom invalide'; exit 1; }
[[ $URL =~ ^https?://[a-zA-Z0-9./:_?%=-]+$ ]] || { echo 'URL invalide'; exit 1; }
id "$USER_NAME" >/dev/null || { echo "Créer le compte $USER_NAME dans Raspberry Pi Imager"; exit 1; }
HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6)
GROUP=$(id -gn "$USER_NAME")
BACKUP=/var/backups/tnt-timer/$(date +%Y%m%d-%H%M%S)
mkdir -p "$BACKUP"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y chromium labwc kanshi lightdm rpd-wayland-core openssh-server wlr-randr
for f in /usr/share/wayland-sessions/rpd-labwc.desktop /usr/share/dispsetup.sh; do
  [[ -f $f ]] || { echo "Composant Raspberry Pi OS absent: $f"; exit 1; }
done
command -v raspi-config >/dev/null
raspi-config nonint do_hostname "$NAME"
raspi-config nonint do_boot_behaviour B4
raspi-config nonint do_blanking 1
systemctl enable --now ssh
systemctl set-default graphical.target
systemctl enable lightdm
for f in /etc/lightdm/lightdm.conf "$HOME_DIR/.config/labwc/autostart" "$HOME_DIR/.config/kanshi/config"; do
  if [[ -e $f ]]; then cp -a --parents "$f" "$BACKUP"; fi
done
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/99-tnt-timer.conf <<EOF
[Seat:*]
greeter-session=pi-greeter-labwc
greeter-hide-users=false
user-session=rpd-labwc
display-setup-script=/usr/share/dispsetup.sh
autologin-user=$USER_NAME
autologin-user-timeout=0
autologin-session=rpd-labwc
EOF
# Le fichier principal a priorité sur les fragments : conserver ses autres réglages.
python3 - "$USER_NAME" <<'PY'
import configparser,sys,pathlib
p=pathlib.Path('/etc/lightdm/lightdm.conf')
c=configparser.ConfigParser(interpolation=None,strict=False)
c.read(p)
if not c.has_section('Seat:*'): c.add_section('Seat:*')
c['Seat:*'].update({'greeter-session':'pi-greeter-labwc','greeter-hide-users':'false','user-session':'rpd-labwc','display-setup-script':'/usr/share/dispsetup.sh','autologin-user':sys.argv[1],'autologin-user-timeout':'0','autologin-session':'rpd-labwc'})
with p.open('w') as f: c.write(f)
PY
install -d -o "$USER_NAME" -g "$GROUP" "$HOME_DIR/.config/labwc" "$HOME_DIR/.config/kanshi"
# Installer l’extension embarquée, sans fichier externe.
if [[ -d "$HOME_DIR/css-injector" ]]; then
  cp -a "$HOME_DIR/css-injector" "$BACKUP/"
fi
install -d -o "$USER_NAME" -g "$GROUP" "$HOME_DIR/css-injector"
python3 - "$HOME_DIR/css-injector/manifest.json" "$URL" <<'PYJSON'
import json, sys
from pathlib import Path
from urllib.parse import urlsplit
url = urlsplit(sys.argv[2])
base = f"{url.scheme}://{url.netloc}{url.path.rstrip('/')}"
matches = list(dict.fromkeys([
    "https://touraine.tech/timer", "https://touraine.tech/timer/*",
    base, base + "/*",
]))
manifest = {
    "manifest_version": 3,
    "name": "Kiosk CSS Injector",
    "version": "1.0",
    "description": "Injecte du CSS pour cacher les scrollbars",
    "content_scripts": [{"matches": matches, "css": ["inject.css"],
                         "run_at": "document_start"}],
}
Path(sys.argv[1]).write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
PYJSON
cat > "$HOME_DIR/css-injector/inject.css" <<'CSS'
/* Cache toutes les scrollbars */
::-webkit-scrollbar {
    width: 0px !important;
    height: 0px !important;
    background: transparent !important;
}

/* Firefox fallback */
html {
    scrollbar-width: none !important;
}

/* Optionnel : empêche tout scroll */
body {
    overflow: hidden !important;
}
CSS
chown "$USER_NAME:$GROUP" "$HOME_DIR/css-injector/manifest.json" "$HOME_DIR/css-injector/inject.css"
chmod 644 "$HOME_DIR/css-injector/manifest.json" "$HOME_DIR/css-injector/inject.css"
cat > "$HOME_DIR/.config/labwc/autostart" <<EOF
# TNT Timer
pgrep -u \$(id -u) -x kanshi >/dev/null || kanshi &
chromium '$URL' --kiosk --noerrdialogs --disable-infobars --no-first-run --password-store=basic --start-maximized --load-extension='$HOME_DIR/css-injector' &
EOF
cat > "$HOME_DIR/.config/kanshi/config" <<'EOF'
profile {
    output DSI-1 enable scale 1.000000 mode 800x480@60.029 position 0,0 transform 180
}
EOF
chown "$USER_NAME:$GROUP" "$HOME_DIR/.config/labwc/autostart" "$HOME_DIR/.config/kanshi/config"
chmod 644 "$HOME_DIR/.config/labwc/autostart" "$HOME_DIR/.config/kanshi/config"
lightdm --show-config
printf '\nInstallation terminée. Sauvegardes : %s\nRedémarrer avec sudo reboot.\n' "$BACKUP"
