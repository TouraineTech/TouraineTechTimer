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
BACKUP=/var/backups/tnt-timer/$(date +%Y%m%d-%H%M%S)-$$
# --- Diagnostic et récupération avant toute utilisation d'APT ---
die() { printf 'ERREUR : %s\n' "$*" >&2; exit 1; }
warn() { printf 'ATTENTION : %s\n' "$*" >&2; }

check_storage() {
  printf '\n=== Vérification du stockage ===\n'
  df -h / /var/lib/dpkg /boot/firmware
  df -i / /var/lib/dpkg /boot/firmware
  for path in / /var/lib/dpkg /boot/firmware; do
    findmnt -T "$path" -o TARGET,SOURCE,FSTYPE,OPTIONS
    opts=$(findmnt -n -T "$path" -o OPTIONS)
    case ",$opts," in
      *,ro,*) die "Le système de fichiers de $path est en lecture seule. Réparer hors ligne." ;;
    esac
  done
  # Raspberry Pi OS récent : ne jamais mettre à jour le noyau sans la partition de démarrage.
  mountpoint -q /boot/firmware || die "/boot/firmware n'est pas monté."
  for f in /boot/firmware/config.txt /boot/firmware/cmdline.txt; do
    [[ -s $f ]] || die "$f est absent ou vide. Restaurer sa sauvegarde avant de continuer."
  done

  # Seuils minimaux de sécurité ; APT vérifie ensuite les besoins réels de la mise à jour.
  free_kib=$(df -Pk /var/lib/dpkg | awk 'END {print $4}')
  free_inodes=$(df -Pi /var/lib/dpkg | awk 'END {print $4}')
  [[ $free_kib =~ ^[0-9]+$ && $free_kib -ge 1048576 ]] ||
    die "Moins de 1 Gio disponible pour APT. Libérer de l'espace avant de continuer."
  [[ $free_inodes =~ ^[0-9]+$ && $free_inodes -ge 10000 ]] ||
    die "Moins de 10 000 inodes disponibles pour APT."

  if kernel_log=$(dmesg -T 2>/dev/null); then
    printf '\nMessages relatifs au stockage (démarrage actuel) :\n'
    printf '%s\n' "$kernel_log" |
      grep -Ei 'mmc|ext4|I/O error|corrupt|buffer error' | tail -80 || true
    if printf '%s\n' "$kernel_log" |
      grep -Ei 'EXT4-fs (error|\([^)]*\):.*error)|Buffer I/O error|I/O error, dev|blk_update_request: I/O error|mmc[0-9].*(error -[0-9]+|timeout|timed out)|Remounting filesystem read-only' |
      grep -Eiv 'error count since last fsck|initial error at time|last error at time' >/dev/null; then
      die "Erreurs de stockage au démarrage actuel. Sauvegarder et vérifier la carte SD hors ligne ; aucune réparation sur une partition montée."
    fi
  else
    warn "Impossible de lire dmesg ; vérifier manuellement les journaux du noyau."
  fi

  # Le compteur ext4 peut inclure des erreurs historiques, même après redémarrage.
  root_source=$(findmnt -n -T / -o SOURCE)
  root_device=$(basename "$(readlink -f "$root_source")")
  if [[ -r /sys/fs/ext4/"$root_device"/errors_count ]]; then
    errors=$(cat /sys/fs/ext4/"$root_device"/errors_count)
    printf 'Compteur d’erreurs ext4 de / : %s\n' "$errors"
    if [[ $errors =~ ^[0-9]+$ && $errors -gt 0 ]]; then
      warn "Des erreurs ext4 ont été enregistrées. Vérifier la carte hors ligne avant usage en conférence."
    fi
  fi
}

prepare_dpkg() {
  printf '\n=== Vérification et récupération de la base dpkg ===\n'
  ls -lh /var/lib/dpkg/status* /var/backups/dpkg.status* 2>/dev/null || true
  # Verrous POSIX identiques à ceux de dpkg/APT : ne jamais supprimer les fichiers lock.
  # Le programme ne modifie status que sous les deux verrous.
  python3 - /var/lib/dpkg /var/backups "$BACKUP" <<'PYDPKG'
import fcntl
import gzip
import os
import pathlib
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import zlib

admin, system_backups, backup = map(pathlib.Path, sys.argv[1:])
status = admin / 'status'
saved = backup / 'dpkg'
saved.mkdir(mode=0o700, exist_ok=True)
locks = []
deadline = time.monotonic() + 180

def acquire(path):
    fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o640)
    while True:
        try:
            fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            locks.append(fd)
            return
        except BlockingIOError:
            if time.monotonic() >= deadline:
                os.close(fd)
                raise RuntimeError(f'Verrou {path} encore occupé après 180 s. Réessayer plus tard.')
            print(f'Attente du verrou {path}...', flush=True)
            time.sleep(3)

def valid(data):
    # Refuser une base vide/tronquée et vérifier sa syntaxe sans toucher à la base réelle.
    if not data.strip() or not data.endswith(b'\n'):
        return False, 'fichier vide ou dernière ligne incomplète'
    with tempfile.TemporaryDirectory(dir=saved) as scratch:
        pathlib.Path(scratch, 'status').write_bytes(data)
        query = subprocess.run(
            ['dpkg-query', '--admindir=' + scratch, '-W',
             '-f=${binary:Package}\t${db:Status-Status}\n'],
            capture_output=True, text=True, errors='replace',
            env={**os.environ, 'LC_ALL': 'C'}
        )
        if query.returncode:
            return False, query.stderr.strip()
        if 'warning:' in query.stderr.lower():
            return False, query.stderr.strip()
        names = {line.split('\t', 1)[0].split(':', 1)[0]
                 for line in query.stdout.splitlines()
                 if '\t' in line and line.split('\t', 1)[1] not in ('not-installed', 'config-files')}
        missing = {'dpkg', 'apt', 'base-files'} - names
        if missing:
            return False, 'paquets système absents : ' + ', '.join(sorted(missing))
        return True, ''

def read_candidate(path):
    return gzip.decompress(path.read_bytes()) if path.suffix == '.gz' else path.read_bytes()

try:
    acquire(admin / 'lock-frontend')
    acquire(admin / 'lock')
    # Toujours conserver le fichier actuel, même corrompu, et status-old avant changement.
    if status.exists():
        shutil.copy2(status, saved / 'status.before')
    old = admin / 'status-old'
    if old.is_file():
        shutil.copy2(old, saved / 'status-old.before')
    ok, reason = valid(status.read_bytes() if status.is_file() else b'')
    if ok:
        print('Base dpkg valide ; aucune restauration nécessaire.')
    else:
        print(f'Base dpkg invalide : {reason}', file=sys.stderr)
        candidates = ([old] if old.is_file() else []) + [
            p for p in system_backups.glob('dpkg.status.*') if p.is_file()
        ]
        # Choisir la sauvegarde valide la plus récente, pas seulement la première disponible.
        candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        for candidate in candidates:
            try:
                data = read_candidate(candidate)
                ok, reason = valid(data)
            except (OSError, EOFError, ValueError, zlib.error) as exc:
                ok, reason = False, str(exc)
            if not ok:
                print(f'Sauvegarde ignorée : {candidate} ({reason})', file=sys.stderr)
                continue
            shutil.copy2(candidate, saved / ('source-' + candidate.name))
            mode = stat.S_IMODE(status.stat().st_mode) if status.exists() else 0o644
            fd, temp = tempfile.mkstemp(prefix='.status.tnt-', dir=admin)
            try:
                with os.fdopen(fd, 'wb') as output:
                    os.fchmod(output.fileno(), mode)
                    output.write(data)
                    output.flush()
                    os.fsync(output.fileno())
                os.replace(temp, status)
                dirfd = os.open(admin, os.O_RDONLY | os.O_DIRECTORY)
                try:
                    os.fsync(dirfd)
                finally:
                    os.close(dirfd)
            finally:
                if os.path.exists(temp):
                    os.unlink(temp)
            print(f'Base restaurée depuis {candidate}. Original conservé dans {saved}.')
            print('Attention : une restauration ancienne peut ne pas refléter les derniers paquets installés.')
            break
        else:
            raise RuntimeError('Aucune sauvegarde dpkg valide. Réparation manuelle ou réinstallation nécessaire.')
    # Vérifier la vraie base, avec les éventuels journaux updates de dpkg, sans les effacer.
    subprocess.run(['dpkg-query', '--admindir=' + str(admin), '-W'],
                   stdout=subprocess.DEVNULL, check=True)
except (OSError, RuntimeError, subprocess.CalledProcessError) as exc:
    print(f'ERREUR dpkg : {exc}', file=sys.stderr)
    sys.exit(1)
finally:
    for fd in reversed(locks):
        os.close(fd)
PYDPKG
}

update_system() {
  printf '\n=== Réparation des paquets et mise à jour complète ===\n'
  # Attendre les verrous APT, préserver les fichiers de configuration locaux.
  apt_options=(-o DPkg::Lock::Timeout=180
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
  apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update

  # Des paquets partiellement configurés peuvent nécessiter une réparation des dépendances.
  if ! dpkg --force-confdef --force-confold --configure -a; then
    warn "Configuration dpkg incomplète ; tentative de réparation des dépendances."
  fi
  apt-get "${apt_options[@]}" -y --no-remove --fix-broken install
  dpkg --force-confdef --force-confold --configure -a
  apt-get "${apt_options[@]}" check

  # Mise à jour complète de la version actuelle de Raspberry Pi OS (pas de changement de distribution).
  # Ne pas supprimer automatiquement de paquets ; si nécessaire, examiner la situation manuellement.
  apt-get "${apt_options[@]}" -y --no-remove dist-upgrade
  apt-get "${apt_options[@]}" -y --no-remove install chromium labwc kanshi lightdm "$desktop_package" openssh-server wlr-randr network-manager
  dpkg-query -W >/dev/null
  apt-get "${apt_options[@]}" check
  audit=$(dpkg --audit)
  if [[ -n $audit ]]; then
    printf '%s\n' "$audit" >&2
    die "dpkg signale encore des anomalies. Ne pas poursuivre la configuration du timer."
  fi
  printf 'Mise à jour et intégrité des paquets vérifiées.\n'
}

# Contrôler le stockage avant de créer les sauvegardes et de modifier le système.
check_storage
# Les paquets et noms de session Labwc diffèrent selon Raspberry Pi OS.
os_codename=$( . /etc/os-release; printf '%s' "${VERSION_CODENAME:-}" )
case "$os_codename" in
  bookworm) desktop_package=raspberrypi-ui-mods; desktop_session=LXDE-pi-labwc ;;
  trixie)   desktop_package=rpd-wayland-core; desktop_session=rpd-labwc ;;
  *) die "Version Raspberry Pi OS non prise en charge : $os_codename" ;;
esac
# Dossier privé : les sauvegardes incluent potentiellement des identifiants Wi-Fi.
install -d -m 700 "$BACKUP"
# Éviter cp -a --parents avec les chemins absolus (Coreutils 9.1, Bookworm).
backup_file() {
  local source_file=$1
  mkdir -p -- "$BACKUP${source_file%/*}"
  cp -a -- "$source_file" "$BACKUP$source_file"
}

backup_file /boot/firmware/config.txt
backup_file /boot/firmware/cmdline.txt
export DEBIAN_FRONTEND=noninteractive
prepare_dpkg
update_system
check_storage
for f in "/usr/share/wayland-sessions/$desktop_session.desktop" /usr/share/dispsetup.sh; do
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
if [[ -z $WIFI_PASSWORD ]] && ( : </dev/tty ) 2>/dev/null; then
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
import tempfile
fd, temp = tempfile.mkstemp(prefix='.tnt-timer-', dir=p.parent)
try:
    with os.fdopen(fd, 'w') as f:
        config.write(f,space_around_delimiters=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(temp, p)
finally:
    if os.path.exists(temp):
        os.unlink(temp)
PYWIFI
  unset WIFI_PASSWORD
  nmcli connection load "$WIFI_KEYFILE"
  echo "Connexion Wi-Fi $WIFI_CONNECTION enregistrée, activation automatique au démarrage."
else
  echo "Aucun mot de passe Wi-Fi fourni : configuration du hotspot ignorée."
  echo "Pour un lancement non interactif, définir TNT_WIFI_PASSWORD dans l'environnement root."
fi

for f in /etc/lightdm/lightdm.conf /etc/lightdm/lightdm.conf.d/99-tnt-timer.conf "$HOME_DIR/.config/labwc/autostart" "$HOME_DIR/.config/kanshi/config"; do
  if [[ -e $f ]]; then backup_file "$f"; fi
done
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/99-tnt-timer.conf <<EOF
[Seat:*]
greeter-session=pi-greeter-labwc
greeter-hide-users=false
user-session=$desktop_session
display-setup-script=/usr/share/dispsetup.sh
autologin-user=$USER_NAME
autologin-user-timeout=0
autologin-session=$desktop_session
EOF
# Le fichier principal a priorité sur les fragments : conserver ses autres réglages.
python3 - "$USER_NAME" "$desktop_session" <<'PY'
import configparser,sys,pathlib
p=pathlib.Path('/etc/lightdm/lightdm.conf')
c=configparser.ConfigParser(interpolation=None,strict=False)
c.read(p)
if not c.has_section('Seat:*'): c.add_section('Seat:*')
c['Seat:*'].update({'greeter-session':'pi-greeter-labwc','greeter-hide-users':'false','user-session':sys.argv[2],'display-setup-script':'/usr/share/dispsetup.sh','autologin-user':sys.argv[1],'autologin-user-timeout':'0','autologin-session':sys.argv[2]})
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
if [[ -f /run/reboot-required ]]; then
  echo "Le système demande un redémarrage suite aux mises à jour."
fi
printf '\nInstallation terminée. Sauvegardes : %s\nRedémarrer avec sudo reboot.\n' "$BACKUP"
