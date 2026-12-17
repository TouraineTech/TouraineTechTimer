#!/usr/bin/env bash
# Préparation hors ligne sur Ubuntu. Aucun paramétrage utilisateur sur la carte.
set -Eeuo pipefail
export LC_ALL=C
die() { echo "ERREUR : $*" >&2; exit 1; }
[[ $# == 1 ]] || die "Usage : sudo bash $0 /dev/sdX"
[[ $EUID == 0 ]] || die "Lancer avec sudo."
for cmd in lsblk blockdev curl sha256sum xz dd cmp growpart partprobe udevadm e2fsck resize2fs debugfs blkid; do
  command -v "$cmd" >/dev/null || die "Commande absente : $cmd (voir README)"
done

disk=$1
[[ $disk =~ ^/dev/sd[a-z]+$ && -b $disk ]] || die "Indiquer le disque USB entier, par exemple /dev/sda."
seqfile=/sys/class/block/${disk##*/}/diskseq
sequence=$(cat "$seqfile") || die "Impossible d'identifier le support."
check_disk() {
  [[ -n $sequence && $(cat "$seqfile") == "$sequence" ]] || die "Support changé ou retiré."
  [[ $(lsblk -dnro TYPE,TRAN,RM,RO "$disk") == "disk usb 1 0" ]] ||
    die "Seuls les lecteurs USB amovibles accessibles en écriture sont acceptés."
  local mounts types
  mounts=$(lsblk -nrpo MOUNTPOINTS "$disk") || die "Lecture des montages impossible."
  [[ -z ${mounts//[[:space:]]/} ]] || die "Partition montée ou swap actif. Démonter la carte puis relancer."
  types=$(lsblk -nro TYPE "$disk") || die "Lecture des partitions impossible."
  if grep -qvE '^(disk|part)$' <<<"$types"; then die "Disque utilisé par un autre volume."; fi
}
lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS "$disk"
check_disk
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

check_disk
lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS "$disk"
printf 'Toutes les données de %s seront perdues. Taper exactement EFFACER %s : ' "$disk" "$disk" >/dev/tty
IFS= read -r answer </dev/tty
[[ $answer == "EFFACER $disk" ]] || die "Annulé avant écriture."
check_disk
dd if=image.img of="$disk" bs=4M conv=fsync status=progress
blockdev --flushbufs "$disk"
echo "Comparaison intégrale de l'image écrite…"
cmp -n "$size" image.img "$disk"
refresh() {
  partprobe "$disk"
  udevadm settle
  check_disk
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
echo "Carte vérifiée. Éjecter $disk avant de la transférer dans le Raspberry Pi."
