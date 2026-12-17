# TouraineTechTimer

Timer de conférence TouraineTech basé sur un Raspberry Pi avec écran tactile, affichant l'application web en mode kiosque.

## Fonctionnalités

- Démarrage automatique de Chromium en plein écran.
- Ouverture automatique de la session utilisateur.
- Désactivation de la mise en veille de l'écran.
- Rotation de l'écran tactile DSI (800 × 480, 180°).
- Masquage des barres de défilement via une extension CSS.
- Activation du serveur SSH.
- Connexion automatique au hotspot Wi-Fi TouraineTech via NetworkManager.
- Diagnostic du stockage et vérification de la partition de démarrage.
- Vérification et restauration automatique de la base dpkg en cas de corruption, si une sauvegarde valide est disponible.
- Réparation des paquets et mise à jour complète de Raspberry Pi OS avant la configuration du timer.
- Sauvegarde des fichiers de configuration modifiés.

## Préparer une carte microSD sur le PC Ubuntu

La configuration de référence est un Raspberry Pi 4 avec Raspberry Pi OS **Bookworm Desktop 64 bits du 16 décembre 2026**. Sur TNTTimer2, après agrandissement hors ligne, le bureau, le kiosque et SSH ont fonctionné après redémarrage. Cette procédure manuelle a servi de modèle à [prepare-tnt-sd.sh](prepare-tnt-sd.sh). La cause des corruptions observées lors de certains premiers démarrages reste inconnue.

**Cette étape efface entièrement le support sélectionné.** La réserver aux nouvelles installations. Pour mettre à jour un timer existant, passer directement à la section Mise à jour.

### 1. Identifier la carte sur le PC

Prévoir 9 Gio libres dans `/var/tmp`, un lecteur USB amovible et une carte de 32 Go. Installer les outils une fois, puis repérer la carte par comparaison avant et après insertion.

```bash
sudo apt install curl coreutils diffutils util-linux xz-utils cloud-guest-utils parted e2fsprogs udev python3 mount eject
lsblk -e 7 -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS
```

Le script accepte uniquement un disque entier `/dev/sdX` USB amovible (RM=1), inscriptible, de 8 à 64 Go décimaux avec secteurs de 512 octets. Ces filtres ne distinguent pas une carte d'une clé USB. Vérifier la cible à chaque insertion. Ne jamais choisir le disque système.

### 2. Écrire et agrandir la carte

Dans cet exemple, la carte est `/dev/sda`. Adapter le nom du disque. Fermer les fichiers et terminaux ouverts sur la carte. **Laisser la carte insérée, même si bootfs est monté.** Si le lecteur indique `0B` ou `No medium found`, retirer puis réinsérer la carte ou rebrancher le lecteur. Vérifier de nouveau le nom et la taille avec `lsblk` avant de relancer.

```bash
curl -fSL https://raw.githubusercontent.com/TouraineTech/TouraineTechTimer/master/prepare-tnt-sd.sh -o prepare-tnt-sd.sh &&
  sudo bash prepare-tnt-sd.sh /dev/sda
```

Le script utilise `2026-12-16-raspios-bookworm-arm64.img.xz` dans le dossier courant si elle existe, sinon il télécharge [l'archive officielle](https://downloads.raspberrypi.com/raspios_oldstable_arm64/images/raspios_oldstable_arm64-2026-12-16/2026-12-16-raspios-bookworm-arm64.img.xz). Il vérifie son SHA256 et la taille décompressée avant de demander de saisir `EFFACER /dev/sda` (adapter au disque). Les fichiers temporaires sont supprimés à la sortie.

Après confirmation uniquement, le script démonte les partitions du disque sélectionné montées sous `/run/media/<utilisateur>/<volume>` ou `/media/<utilisateur>/<volume>`. Il refuse les montages hors de ces dossiers, les montages multiples, le swap actif et les volumes dépendants détectés. Un démontage occupé interrompt la procédure sans forcer. Si le bureau remonte constamment les partitions, désactiver temporairement le montage automatique. Ne pas changer de carte pendant la préparation.

Il demande un accès exclusif pour écrire l'image, compare les octets relus, agrandit la partition 2 avec `growpart` puis ext4 avec `resize2fs`. Il contrôle ext4 hors ligne avant et après l'agrandissement et compare les deux versions de `/etc/passwd`. En cas d'échec, ne pas démarrer sur une carte partiellement préparée. Après vérification, le script tente une éjection automatique. Attendre « Carte vérifiée et éjectée » avant le retrait. Si l’éjection automatique est indisponible, éjecter manuellement depuis le bureau. Pour préparer la carte suivante, vérifier de nouveau son nom et sa capacité puis relancer le script.

### 3. Premier démarrage sur le Raspberry Pi

Insérer la carte, brancher l'écran et un clavier, puis démarrer. Dans l'assistant, choisir la langue, le clavier, créer le compte `tourainetech` avec son mot de passe et configurer Internet. Pour installer à distance, activer SSH dans l'interface graphique ou via `sudo raspi-config` (Interface Options → SSH), puis relever l'adresse avec `hostname -I`. Sinon, utiliser un terminal sur le Pi. Vérifier que le bureau revient après un redémarrage avant d'installer le kiosque.

## Prérequis sur le Raspberry Pi

- Raspberry Pi OS Desktop avec Labwc. Le script sélectionne `raspberrypi-ui-mods` et `LXDE-pi-labwc` sur Bookworm, `rpd-wayland-core` et `rpd-labwc` sur Trixie. La préparation automatisée produit uniquement une carte Bookworm.
- Écran tactile compatible avec la configuration DSI prévue.
- Compte utilisateur `tourainetech`, créé au premier démarrage ou avec Raspberry Pi Imager.
- Connexion Internet initiale pour télécharger le script et les paquets (Ethernet recommandé).
- Partition `/boot/firmware` montée avec des fichiers `config.txt` et `cmdline.txt` non vides.
- Au minimum 1 Gio d’espace libre et 10 000 inodes disponibles sur le système de fichiers de `/var/lib/dpkg` ; prévoir davantage pour les mises à jour.
- Alimentation stable et carte SD en bon état.

## Installation du kiosque sur le Raspberry Pi

Depuis le terminal du Raspberry Pi ou une session SSH, exécuter :

```bash
curl -fSL https://raw.githubusercontent.com/TouraineTech/TouraineTechTimer/master/install-tnt-timer.sh -o /tmp/install-tnt-timer.sh \
  && sudo bash /tmp/install-tnt-timer.sh TNTTimer1 \
  && sudo reboot
```

Remplacer `TNTTimer1` par le nom du timer (`TNTTimer2`, `TNTTimer3`, etc.). Le redémarrage ne sera déclenché que si le script se termine sans erreur.

Prévoir suffisamment de temps pour la mise à jour du système. Ne pas couper l'alimentation ou interrompre la connexion SSH pendant l'installation.

Pendant l'installation, saisir le mot de passe du hotspot TouraineTech lorsqu'il est demandé. La saisie est masquée. Appuyer sur Entrée sans saisir de mot de passe permet d'ignorer la configuration Wi-Fi.

Si le mot de passe a été fourni et le hotspot est disponible, NetworkManager tentera de s'y connecter automatiquement. Chromium démarrera en mode kiosque après redémarrage.

## Déroulement de l'installation

### 1. Contrôle du stockage

Avant et après la mise à jour des paquets, le script vérifie :

- l'espace disque et les inodes disponibles ;
- les montages et leur état en lecture/écriture ;
- la présence de la partition de démarrage et le contenu non vide de `config.txt` et `cmdline.txt` ;
- les messages du noyau relatifs aux erreurs MMC, ext4 et d'entrée/sortie.

Les erreurs de stockage détectées pendant le démarrage actuel interrompent l'installation. Un compteur ext4 historique non nul déclenche un avertissement. Ces contrôles ne permettent pas de garantir l'état matériel d'une carte SD.

### 2. Vérification et réparation de dpkg

Le script attend la libération des verrous dpkg pendant un maximum de 180 secondes, sans supprimer les fichiers de verrouillage ni arrêter de force un autre processus APT.

Il conserve une copie de la base actuelle, puis vérifie la syntaxe de `/var/lib/dpkg/status` et la présence de paquets système indispensables.

Si la base est corrompue, vide ou tronquée, il recherche une sauvegarde valide parmi :

- `/var/lib/dpkg/status-old` ;
- `/var/backups/dpkg.status.*`, y compris les archives compressées `.gz`.

La sauvegarde valide la plus récente est restaurée de façon atomique. Si aucune sauvegarde ne passe les contrôles, le script s'arrête sans écraser la base actuelle. Une sauvegarde ancienne peut ne pas refléter les derniers paquets installés : il est recommandé de vérifier le système après restauration.

### 3. Mise à jour complète du système

Après validation de dpkg, le script procède dans cet ordre :

1. Actualisation des index APT.
2. Configuration des paquets en attente avec `dpkg --configure -a`.
3. Réparation des dépendances avec `apt-get --fix-broken install`.
4. Mise à jour complète avec `apt-get dist-upgrade`.
5. Installation des dépendances du timer.
6. Contrôles finaux avec `dpkg-query`, `apt-get check` et `dpkg --audit`.

La mise à jour concerne la version actuelle de Raspberry Pi OS : elle ne change pas de distribution. Les fichiers de configuration locaux sont privilégiés et aucun paquet n'est supprimé automatiquement. Si APT exige une suppression de paquet pour poursuivre, l'installation s'arrête afin de permettre une intervention manuelle.

### 4. Configuration du timer

Une fois les contrôles réussis, le script configure le nom de la machine, SSH, la session automatique, le réseau Wi-Fi, Chromium en mode kiosque, la rotation de l'écran et l'extension CSS.

## Réseau Wi-Fi de la régie

| Paramètre | Valeur par défaut |
| --- | --- |
| SSID | `TouraineTech` |
| Profil NetworkManager | `TouraineTech-Hotspot` |
| Passerelle du hotspot | `10.42.0.1` |
| Sous-réseau | `10.42.0.0/24` |
| Sécurité | WPA2-PSK |
| Attribution IP | DHCP |
| Priorité de connexion | 100 |

Le PC de régie Ubuntu Studio partage sa connexion Ethernet avec les timers via son hotspot Wi-Fi. Si le réseau du lieu utilise un portail captif, authentifier le PC de régie au préalable. Le partage Internet dépend des restrictions du réseau du lieu.

Le réseau local peut fonctionner sans Internet, mais l'application web du timer nécessite un accès à son serveur.

Le mot de passe Wi-Fi n'est pas inclus dans le dépôt. Il est enregistré localement dans un profil NetworkManager accessible uniquement à root (permissions 600).

## Personnalisation

Le script accepte deux arguments positionnels :

```bash
sudo bash /tmp/install-tnt-timer.sh TNTTimer2 https://admin.touraine.tech/public/timer
```

| Variable d'environnement | Valeur par défaut | Description |
| --- | --- | --- |
| `TNT_USER` | `tourainetech` | Utilisateur de la session kiosque |
| `TNT_WIFI_SSID` | `TouraineTech` | Nom du réseau Wi-Fi |
| `TNT_WIFI_CONNECTION` | `TouraineTech-Hotspot` | Nom du profil NetworkManager |
| `TNT_WIFI_PASSWORD` | Saisie interactive | Mot de passe Wi-Fi |

Exemple avec un SSID personnalisé :

```bash
sudo TNT_WIFI_SSID=TouraineTech-Test bash /tmp/install-tnt-timer.sh TNTTimer2
```

Pour une installation automatisée, fournir `TNT_WIFI_PASSWORD` via un environnement root sécurisé. Ne pas inscrire le mot de passe dans le dépôt ou dans une commande conservée dans l'historique du terminal.

## Contrôle après redémarrage

Vérifier le lancement du timer en plein écran, la rotation, l'absence de demande de mot de passe et la reconnexion au hotspot. Sur le Pi, contrôler le nom choisi, les services, l'alimentation, les paquets et les messages du noyau.

```bash
hostname
systemctl --failed
vcgencmd get_throttled
sudo dpkg --audit
sudo apt-get check
sudo dmesg | grep -Ei 'EXT4-fs (error|warning)|I/O error|mmc.*(error|timeout)'
```

Résultats attendus sur le Pi 4 de référence : aucun service en échec, `throttled=0x0`, audit silencieux, contrôle APT sans erreur et aucune ligne de stockage correspondante. Ces vérifications portent sur le démarrage courant.

## Administration et dépannage

### Vérifier le réseau

```bash
nmcli device status
nmcli connection show --active
hostname -I
```

### Forcer la connexion au hotspot

```bash
sudo nmcli connection up TouraineTech-Hotspot
```

### Modifier le mot de passe Wi-Fi

Relancer le script en conservant le nom du timer et saisir le nouveau mot de passe lorsqu'il est demandé, pour actualiser le profil persistant. Une mise à jour complète du système n'est pas nécessaire pour un simple changement de mot de passe : on peut également modifier le profil NetworkManager depuis l'interface graphique.

### Accéder au timer en SSH

```bash
ssh tourainetech@TNTTimer1.local
```

Si la résolution mDNS n'est pas disponible, utiliser l'adresse IP du Raspberry Pi.

Depuis le PC de régie, afficher les voisins réseau connus :

```bash
ip neigh show dev wlo1
```

### Vérifier les services

```bash
systemctl status NetworkManager ssh lightdm
journalctl -u NetworkManager -b --no-pager
```

### Vérifier l'intégrité de la base des paquets

```bash
sudo dpkg-query -W >/dev/null
sudo dpkg --audit
sudo apt-get check
```

En cas d'erreur de verrouillage, vérifier le processus propriétaire et attendre la fin d'une éventuelle mise à jour :

```bash
ps aux | grep -E 'apt|dpkg|packagekit|unattended'
```

Ne pas supprimer manuellement les fichiers de verrouillage dpkg/APT.

### Vérifier le stockage et la partition de démarrage

```bash
df -h
df -i
findmnt /
findmnt /boot/firmware
sudo ls -lh /boot/firmware/{config.txt,cmdline.txt}
sudo dmesg -T | grep -Ei 'mmc|ext4|I/O error|corrupt|buffer error' | tail -80
```

En cas d'erreurs matérielles, de fichiers tronqués à répétition ou de système de fichiers en lecture seule, sauvegarder les données et vérifier la carte SD hors ligne avant de relancer le script. Ne jamais lancer une réparation `fsck` sur une partition montée. Remplacer la carte si les corruptions réapparaissent.

### Redémarrer le timer

```bash
sudo reboot
```

## Mise à jour

Relancer la commande d'installation avec le nom du timer existant. Elle effectue à nouveau les diagnostics, la réparation éventuelle de dpkg et la mise à jour complète du système, puis réapplique la configuration du timer.

Les sauvegardes sont conservées dans un dossier horodaté sous `/var/backups/tnt-timer/` (permissions 700). Elles comprennent notamment :

- `dpkg/status.before` : copie de la base dpkg avant intervention, même si elle est corrompue ;
- `dpkg/status-old.before` : sauvegarde précédente si elle existe ;
- `dpkg/source-*` : sauvegarde sélectionnée si une restauration a été effectuée ;
- les fichiers de la partition de démarrage et les fichiers de configuration concernés, lorsqu'ils existent.

Ces sauvegardes peuvent contenir des secrets Wi-Fi : les conserver sur le Raspberry Pi avec un accès restreint.

**Un redémarrage est recommandé après la mise à jour**, notamment si le noyau ou le firmware ont changé.

## Limites de la réparation automatique

Le script ne réalise pas de réparation du système de fichiers monté, ne répare pas une carte SD physiquement endommagée et ne garantit pas la récupération de tous les paquets si la base dpkg a été restaurée depuis une sauvegarde ancienne.

La restauration de dpkg a été testée sur des bases de test saines et corrompues, avec sauvegardes ordinaires et compressées. L’installation du kiosque a été validée sur TNTTimer2 sous Bookworm. Vérifier chaque carte après redémarrage avant déploiement.

## Projet

Développé pour les conférences TouraineTech.

- Site : https://touraine.tech
- Dépôt : https://github.com/TouraineTech/TouraineTechTimer
