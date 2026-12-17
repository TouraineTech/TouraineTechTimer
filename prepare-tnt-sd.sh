#!/usr/bin/env bash
# Préparation hors ligne sur Ubuntu. Le deuxième argument active le kiosque automatique.
set -Eeuo pipefail
export LC_ALL=C
die() { echo "ERREUR : $*" >&2; exit 1; }
# Le fichier local est traité comme des données, jamais exécuté par le shell.
profile() {
  python3 - "$@" <<'PYPROFILE'
import warnings, getpass, hashlib, os, re, stat, subprocess, sys, uuid
from pathlib import Path

path = "tnt-timer.txt"
warnings.simplefilter("error", getpass.GetPassWarning)
def ask(label, default):
    with open("/dev/tty", "r", encoding="utf-8") as tty:
        print(f"{label} [{default}] : ", file=sys.stderr, end="", flush=True)
        return tty.readline().strip() or default

def secret(label, minimum, maximum):
    value = getpass.getpass(label + " : ")
    if not minimum <= len(value.encode()) <= maximum or "\0" in value or "\n" in value:
        sys.exit(f"Longueur requise : {minimum} à {maximum} octets.")
    if value != getpass.getpass("Confirmer : "):
        sys.exit("Les mots de passe diffèrent.")
    return value

def validate(user, ssid):
    if not re.fullmatch("[a-z][a-z0-9-]{0,30}[a-z0-9]|[a-z]", user) or user == "root":
        sys.exit("Nom d’utilisateur invalide.")
    if not re.fullmatch(r"[a-zA-Z0-9_. -]{1,32}", ssid) or ssid != ssid.strip():
        sys.exit("SSID invalide (1 à 32 caractères simples).")

if sys.argv[1] == "init":
    if os.path.lexists(path):
        sys.exit("tnt-timer.txt existe déjà. Le déplacer avant de recréer le profil.")
    user = ask("Compte Raspberry Pi", "tourainetech")
    ssid = ask("SSID WPA2", "TouraineTech")
    validate(user, ssid)
    password = secret("Mot de passe du compte", 12, 128)
    wifi = secret("Mot de passe Wi-Fi", 8, 63)
    digest = subprocess.check_output(["openssl","passwd","-6","-stdin"],
                                     input=password+"\n", text=True).strip()
    psk = hashlib.pbkdf2_hmac("sha1", wifi.encode(), ssid.encode(), 4096, 32).hex()
    with os.fdopen(os.open(path, os.O_CREAT|os.O_EXCL|os.O_WRONLY, 0o600), "w") as f:
        f.write(f"USER={user}\nPASSWORD_HASH={digest}\nSSID={ssid}\nWIFI_PSK={psk}\n")
    print("Profil créé : tnt-timer.txt (privé, à conserver sur le PC).")
    sys.exit(0)

try:
    fd = os.open(path, os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
except OSError:
    sys.exit("Profil inaccessible. Créer tnt-timer.txt avec --init-config dans ce dossier.")
info = os.fstat(fd)
if (not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077 or info.st_size > 4096
        or info.st_uid not in (0, int(os.getenv("SUDO_UID", "0")))):
    sys.exit("Profil refusé. Vérifier le propriétaire et chmod 600 tnt-timer.txt.")
data = {}
with os.fdopen(fd, encoding="utf-8") as f:
    for line in f:
        key, sep, value = line.rstrip("\n").partition("=")
        if not sep or key in data:
            sys.exit("Ligne de profil invalide.")
        data[key] = value
if set(data) != {"USER","PASSWORD_HASH","SSID","WIFI_PSK"}:
    sys.exit("Champs du profil invalides.")
user, ssid = data["USER"], data["SSID"]
validate(user, ssid)
digest, psk = data["PASSWORD_HASH"], data["WIFI_PSK"]
if not re.fullmatch(r"\$6\$[./a-zA-Z0-9]{1,16}\$[./a-zA-Z0-9]{86}",digest) or not re.fullmatch("[0-9a-f]{64}",psk):
    sys.exit("Empreinte ou clé invalide.")
work = Path(sys.argv[2])
(work/"userconf.txt").write_text(f"{user}:{digest}\n")
(work/"username").write_text(user+"\n")
(work/"wifi").write_text(f"""[connection]
id=TouraineTech-Hotspot
uuid={uuid.uuid4()}
type=wifi
autoconnect=true
autoconnect-priority=100
autoconnect-retries=0

[wifi]
mode=infrastructure
ssid={ssid}

[wifi-security]
key-mgmt=wpa-psk
psk={psk}

[ipv4]
method=auto

[ipv6]
method=auto
""")
print(f"Compte : {user} | Wi-Fi : {ssid} | France | Europe/Paris")
PYPROFILE
}
if [[ $# == 1 && $1 == --init-config ]]; then
  profile init
  exit 0
fi
[[ $# == 1 || $# == 2 ]] || die "Usage : sudo bash $0 /dev/sdX [TNTTimer3] ou bash $0 --init-config"
timer=${2-}
if [[ $# == 2 ]]; then
  [[ $timer =~ ^[A-Za-z][A-Za-z0-9-]{0,61}[A-Za-z0-9]$ ]] || die "Nom de timer invalide."
fi

[[ $EUID == 0 ]] || die "Lancer avec sudo."
for cmd in lsblk blockdev curl sha256sum xz dd cmp growpart partprobe udevadm e2fsck resize2fs debugfs blkid python3 umount mount mountpoint; do
  command -v "$cmd" >/dev/null || die "Commande absente : $cmd (voir README)"
done

disk=$1
[[ $disk =~ ^/dev/sd[a-z]+$ && -b $disk ]] || die "Indiquer le disque USB entier, par exemple /dev/sda."
seqfile=/sys/class/block/${disk##*/}/diskseq
sequence=$(cat "$seqfile") || die "Impossible d'identifier le support."
check_medium() {
  local capacity
  capacity=$(lsblk -bdnro SIZE "$disk") || die "Lecteur inaccessible."
  [[ $capacity =~ ^[0-9]+$ && $capacity != 0 ]] ||
    die "Lecteur vide (0 octet). Réinsérer la carte ou rebrancher le lecteur, puis vérifier son nom avec lsblk."
  [[ -n $sequence && $(cat "$seqfile") == "$sequence" ]] || die "Support changé ou retiré."
  [[ $(lsblk -dnro TYPE,TRAN,RM,RO "$disk") == "disk usb 1 0" ]] ||
    die "Seuls les lecteurs USB amovibles accessibles en écriture sont acceptés."
}

# Inspecter tous les volumes avant de démonter quoi que ce soit. Seuls les
# montages automatiques du bureau sont admis, jamais un volume système ou swap.
desktop_partitions() {
  lsblk -Jlo PATH,TYPE,MOUNTPOINTS "$disk" | python3 -c '
import json, re, sys
disk = sys.argv[1]
rows = json.load(sys.stdin)["blockdevices"]
if not rows or rows[0]["path"] != disk or rows[0]["type"] != "disk":
    sys.exit("Disque non identifié.")
for row in rows:
    path = row["path"]
    if path != disk and (row["type"] != "part" or not re.fullmatch(disk + r"[0-9]+", path)):
        sys.exit("Volume dépendant actif : " + path)
    mounts = [m for m in row["mountpoints"] if m]
    if not mounts:
        continue
    if (path == disk or len(mounts) != 1 or
            not re.fullmatch(r"/(?:run/)?media/[^/]+/[^/]+", mounts[0])):
        sys.exit(f"Montage protégé, multiple ou swap actif : {path} {mounts!r}")
    print(path)
' "$disk"
}

check_disk() {
  local partitions
  check_medium
  partitions=$(desktop_partitions) || die "Support en cours d’utilisation."
  [[ -z $partitions ]] || die "Partition remontée. Désactiver le montage automatique et relancer."
}

unmount_card() {
  local partitions part
  check_medium
  partitions=$(desktop_partitions) || die "Démontage refusé."
  for part in $partitions; do
    check_medium
    echo "Démontage de $part…"
    umount -- "$part" || die "Fermer les fichiers et terminaux ouverts sur $part puis relancer."
  done
  check_disk
}

lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS "$disk"
check_medium
desktop_partitions >/dev/null || die "Support en cours d’utilisation."
bytes=$(blockdev --getsize64 "$disk")
(( bytes >= 8000000000 && bytes <= 64000000000 )) || die "Capacité hors plage (8 à 64 Go)."
[[ $(blockdev --getss "$disk") == 512 ]] || die "Secteurs de 512 octets requis."

image=2026-12-16-raspios-bookworm-arm64.img.xz
url=https://downloads.raspberrypi.com/raspios_oldstable_arm64/images/raspios_oldstable_arm64-2026-12-16/$image
sha=d91034a00d25c7736356d2032ea6b4a2f3ab339855b6b364a840c7ac2742914b
work=$(mktemp -d /var/tmp/tnt-sd.XXXXXXXX)
cleanup() {
  # Ne jamais supprimer récursivement une partition encore montée.
  local dir
  for dir in "$work/bootfs" "$work/rootfs"; do
    if [[ -d $dir ]]; then
      if mountpoint -q "$dir"; then
        umount "$dir" || { echo "Démontage manuel requis : $dir" >&2; return 1; }
      fi
      rmdir "$dir" || return 1
    fi
  done
  rm -rf -- "$work"
}
trap cleanup EXIT
if [[ -n $timer ]]; then
  echo "Installation automatique : $timer"
  profile read "$work"
  # Épingler la version validée, sans exécuter un master variable sur le Pi.
  installer_sha=d99c4e6b2489f21e89b9e5bdda518288e2d7a5c3b3bb7b54d10a17f0f71ab60d
  if [[ -f install-tnt-timer.sh && ! -L install-tnt-timer.sh ]] &&
     [[ $(sha256sum install-tnt-timer.sh) == "$installer_sha  install-tnt-timer.sh" ]]; then
    cp install-tnt-timer.sh "$work/installer"
  else
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
      https://raw.githubusercontent.com/TouraineTech/TouraineTechTimer/56e569721ba077e5823855585a083d8c3f70b20e/install-tnt-timer.sh \
      -o "$work/installer"
  fi
  echo "$installer_sha  $work/installer" | sha256sum -c -
  bash -n "$work/installer"
else
  echo "Carte standard sans installation automatique."
fi

trap 'echo "Échec ligne $LINENO. Ne pas démarrer sur une carte incomplète." >&2' ERR
if [[ -f $image && ! -L $image ]]; then
  echo "Utilisation de $image dans le dossier courant."
  cp -- "$image" "$work/image.xz"
else
  curl -fL --proto '=https' --proto-redir '=https' --retry 3 "$url" -o "$work/image.xz"
fi
cd "$work"
echo "$sha  image.xz" | sha256sum -c -
xz -dc image.xz > image.img
size=$(stat -c %s image.img)
[[ $size == 6257901568 ]] || die "Taille de l'image inattendue."

check_medium
desktop_partitions >/dev/null || die "Support en cours d’utilisation."
lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS "$disk"
printf 'Les partitions de %s seront démontées et toutes ses données effacées. Taper exactement EFFACER %s : ' "$disk" "$disk" >/dev/tty
IFS= read -r answer </dev/tty
[[ $answer == "EFFACER $disk" ]] || die "Annulé avant écriture."
unmount_card
# Linux refuse O_EXCL si un autre système de fichiers utilise le disque.
# Conserver le descripteur exclusif pendant toute l’écriture de dd.
python3 - "$disk" "$sequence" <<'PYWRITE'
import os, sys
disk, sequence = sys.argv[1:]
try:
    fd = os.open(disk, os.O_WRONLY | os.O_EXCL)
except OSError as exc:
    sys.exit(f"Accès exclusif refusé : {exc}")
with open("/sys/class/block/" + os.path.basename(disk) + "/diskseq") as f:
    if f.read().strip() != sequence:
        sys.exit("Support changé avant écriture.")
os.dup2(fd, 1)
os.execvp("dd", ["dd", "if=image.img", "bs=4M", "conv=fsync", "status=progress"])
PYWRITE
check_medium
blockdev --flushbufs "$disk"
echo "Comparaison intégrale de l'image écrite…"
cmp -n "$size" image.img "$disk"
refresh() {
  partprobe "$disk"
  udevadm settle
  unmount_card
  [[ $(blkid -p -s TYPE -o value "${disk}1") == vfat &&
     $(blkid -p -s TYPE -o value "${disk}2") == ext4 ]] || die "Partitions inattendues."
}
refresh
root=${disk}2
read_accounts() {
  debugfs -R 'cat /etc/passwd' "$root" > "$1"
  if ! grep -q '^lightdm:' "$1" || ! grep -q '^rpi-first-boot-wizard:' "$1"; then
    die "Comptes système manquants."
  fi
}
read_accounts before
check_disk
growpart "$disk" 2
refresh
e2fsck -fn "$root"
check_disk
resize2fs "$root"
sync
blockdev --flushbufs "$root"
check_disk
e2fsck -fn "$root"
read_accounts after
cmp before after
personalize_card() {
  local user base units
  user=$(cat username)
  if grep -q "^$user:" before && [[ $user != pi ]]; then die "Compte déjà réservé sur l’image."; fi
  check_disk
  mkdir rootfs bootfs
  mount -t ext4 -o nodev,nosuid,noexec "$root" rootfs
  mount -t vfat -o nodev,nosuid,noexec,umask=077 "${disk}1" bootfs
  [[ -s bootfs/config.txt && -s bootfs/cmdline.txt && -s rootfs/usr/lib/userconf-pi/userconf-service ]] ||
    die "Image Bookworm incomplète."
  printf '%s\n' "$timer" > rootfs/etc/hostname
  sed -i -E "s/^127\\.0\\.1\\.1[[:space:]].*/127.0.1.1\t$timer/" rootfs/etc/hosts
  install -d -m 700 rootfs/etc/NetworkManager/system-connections
  install -m 600 wifi rootfs/etc/NetworkManager/system-connections/tnt-timer-hotspot.nmconnection
  cp userconf.txt bootfs/userconf.txt
  touch bootfs/ssh
  base=rootfs/usr/local/lib/tnt-timer
  units=rootfs/etc/systemd/system
  install -d "$base" "$units/multi-user.target.wants"
  install -m 755 installer "$base/install-tnt-timer.sh"
  printf '%s\n' "$timer" > "$base/hostname"
  install -m 644 username "$base/username"
  cat > "$base/firstboot.sh" <<'FIRSTBOOT'
#!/usr/bin/env bash
set -Eeuo pipefail
cd /usr/local/lib/tnt-timer
state=/var/lib/tnt-timer
[[ ! -e $state/done ]] || exit 0
touch /var/log/tnt-firstboot.log
chmod 600 /var/log/tnt-firstboot.log
exec >>/var/log/tnt-firstboot.log 2>&1
trap 'echo "Échec ligne $LINENO. Corriger puis relancer tnt-firstboot.service."' ERR
date -Is
export TNT_USER
TNT_USER=$(cat username)
export SUDO_USER="$TNT_USER" DEBIAN_FRONTEND=noninteractive
[[ $(id -u "$TNT_USER") == 1000 ]] || { echo "Compte initial non configuré."; exit 1; }
systemctl enable --now ssh
# Sur Bookworm, la notification finale au panneau graphique peut échouer
# sans bus de session. Ne poursuivre qu'après vérification du réglage.
if ! raspi-config nonint do_wifi_country FR; then
  grep -Eq '(^|[[:space:]])cfg80211[.]ieee80211_regdom=FR([[:space:]]|$)' /boot/firmware/cmdline.txt
  iw reg set FR
  echo "Pays Wi-Fi FR enregistré et réappliqué sans session graphique."
fi
nmcli radio wifi on
timedatectl set-timezone Europe/Paris
raspi-config nonint do_configure_keyboard fr
raspi-config nonint do_change_locale fr_FR.UTF-8
echo "Attente du réseau et de la synchronisation de l’heure (10 minutes maximum)."
deadline=$((SECONDS + 600))
until curl -fsS --max-time 10 -o /dev/null https://deb.debian.org/debian/dists/bookworm/InRelease; do
  if (( SECONDS >= deadline )); then echo "Dépôt Debian inaccessible."; exit 1; fi
  sleep 10
done
# Le profil NetworkManager est déjà présent. Aucun secret à passer au script.
bash ./install-tnt-timer.sh "$(cat hostname)"
touch "$state/done"
echo "Installation terminée. Redémarrage."
sync
systemctl --no-block reboot
FIRSTBOOT
  chmod 755 "$base/firstboot.sh"
  cat > "$units/tnt-firstboot.service" <<'UNIT'
[Unit]
Description=Installation initiale du kiosque TouraineTech
After=userconfig.service sshswitch.service NetworkManager.service resize2fs_once.service
Wants=NetworkManager.service
ConditionPathExists=!/var/lib/tnt-timer/done
RequiresMountsFor=/boot/firmware

[Service]
Type=exec
StateDirectory=tnt-timer
ExecStart=/usr/local/lib/tnt-timer/firstboot.sh
Restart=no
StandardInput=null

[Install]
WantedBy=multi-user.target
UNIT
  ln -s ../tnt-firstboot.service "$units/multi-user.target.wants/tnt-firstboot.service"
  cmp userconf.txt bootfs/userconf.txt
  cmp wifi rootfs/etc/NetworkManager/system-connections/tnt-timer-hotspot.nmconnection
  cmp installer "$base/install-tnt-timer.sh"
  bash -n "$base/firstboot.sh"
  sync
  umount bootfs
  umount rootfs
  check_disk
  e2fsck -fn "$root"
  echo "Personnalisation prête pour $timer."
}
if [[ -n $timer ]]; then personalize_card; fi
sync
unmount_card
if command -v eject >/dev/null && eject --no-partitions-unmount "$disk"; then
  echo "Carte vérifiée et éjectée. Retirer la carte du lecteur."
else
  echo "Carte vérifiée et démontée. Éjection automatique indisponible : éjecter $disk manuellement avant retrait." >&2
fi
