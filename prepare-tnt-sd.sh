#!/usr/bin/env bash
# Préparation hors ligne sur Ubuntu. Aucun paramétrage utilisateur sur la carte.
set -Eeuo pipefail
export LC_ALL=C
die() { echo "ERREUR : $*" >&2; exit 1; }
[[ $# == 1 ]] || die "Usage : sudo bash $0 /dev/sdX"
[[ $EUID == 0 ]] || die "Lancer avec sudo."
for cmd in lsblk blockdev curl sha256sum xz dd cmp growpart partprobe udevadm e2fsck resize2fs debugfs blkid python3 umount; do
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
trap 'rm -rf -- "$work"' EXIT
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
sync
unmount_card
if command -v eject >/dev/null && eject --no-partitions-unmount "$disk"; then
  echo "Carte vérifiée et éjectée. Retirer la carte du lecteur."
else
  echo "Carte vérifiée et démontée. Éjection automatique indisponible : éjecter $disk manuellement avant retrait." >&2
fi
