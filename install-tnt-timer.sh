#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "Erreur ligne $LINENO" >&2' ERR
if (( EUID != 0 )); then echo "Lancer avec sudo"; exit 1; fi
NAME=${1:-TNTTimer1}
URL=${2:-https://admin.touraine.tech/public/timer}
USER_NAME=${TNT_USER:-tourainetech}
WIFI_SSID=${TNT_WIFI_SSID:-TouraineTech}
WIFI_PASSWORD=${TNT_WIFI_PASSWORD:-}
WIFI_CONNECTION=${TNT_WIFI_CONNECTION:-TouraineTech-Hotspot}
[[ $NAME =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || { echo 'Nom invalide'; exit 1; }
[[ $URL =~ ^https?://[a-zA-Z0-9./:_?%=-]+$ ]] || { echo 'URL invalide'; exit 1; }
id "$USER_NAME" >/dev/null || { echo "Créer le compte $USER_NAME dans Raspberry Pi Imager"; exit 1; }
HOME_DIR=$(getent passwd "$USER_NAME" | cut -d: -f6)
GROUP=$(id -gn "$USER_NAME")
BACKUP=/var/backups/tnt-timer/$(date +%Y%m%d-%H%M%S)
mkdir -p "$BACKUP"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y chromium labwc kanshi lightdm rpd-wayland-core openssh-server wlr-randr network-manager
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

# Profil Wi-Fi système, disponible dès le démarrage (avant l'ouverture de session kiosque).
# Ne jamais inscrire un mot de passe Wi-Fi dans ce script public ou dans l'historique shell.
if [[ -z $WIFI_PASSWORD && -r /dev/tty ]]; then
  printf 'Mot de passe Wi-Fi pour le hotspot « %s » (Entrée pour ignorer) : ' "$WIFI_SSID" > /dev/tty
  IFS= read -r -s WIFI_PASSWORD < /dev/tty
  printf '\n' > /dev/tty
fi
if [[ -n $WIFI_PASSWORD ]]; then
  if (( ${#WIFI_PASSWORD} < 8 || ${#WIFI_PASSWORD} > 63 )); then
    echo 'Le mot de passe Wi-Fi WPA2 doit contenir entre 8 et 63 caractères.' >&2
    exit 1
  fi
  systemctl enable --now NetworkManager
  # Créer ou actualiser la connexion persistante ; ne pas couper une éventuelle connexion SSH Wi-Fi.
  # Le profil système NetworkManager est chargé au prochain démarrage.
  # Mode 600 : seul root peut lire le mot de passe Wi-Fi.
  WIFI_KEYFILE="/etc/NetworkManager/system-connections/tnt-timer-hotspot.nmconnection"
  if [[ -f $WIFI_KEYFILE ]]; then cp -a "$WIFI_KEYFILE" "$BACKUP/"; fi
  # Conserver l'UUID du profil existant pour des relances sans doublon.
  UUID=$(nmcli -g connection.uuid connection show "$WIFI_CONNECTION" 2>/dev/null || true)
  [[ -n $UUID ]] || UUID=$(cat /proc/sys/kernel/random/uuid)
  export WIFI_KEYFILE UUID WIFI_CONNECTION WIFI_SSID WIFI_PASSWORD
  python3 - <<'PYWIFI'
import configparser, os, pathlib
config=configparser.ConfigParser(interpolation=None)
config.optionxform=str
config['connection']={'id':os.environ['WIFI_CONNECTION'],'uuid':os.environ['UUID'],'type':'wifi','autoconnect':'true','autoconnect-priority':'100'}
config['wifi']={'mode':'infrastructure','ssid':os.environ['WIFI_SSID']}
config['wifi-security']={'key-mgmt':'wpa-psk','psk':os.environ['WIFI_PASSWORD']}
config['ipv4']={'method':'auto'}
config['ipv6']={'method':'auto'}
p=pathlib.Path(os.environ['WIFI_KEYFILE'])
with p.open('w') as f: config.write(f,space_around_delimiters=False)
p.chmod(0o600)
PYWIFI
  unset WIFI_PASSWORD
  nmcli connection load "$WIFI_KEYFILE"
  echo "Connexion Wi-Fi $WIFI_CONNECTION enregistrée, activation automatique au démarrage."
else
  echo "Aucun mot de passe Wi-Fi fourni : configuration du hotspot ignorée."
  echo "Pour un lancement non interactif, définir TNT_WIFI_PASSWORD dans l'environnement root."
fi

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
