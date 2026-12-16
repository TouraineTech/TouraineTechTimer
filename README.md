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

## Prérequis

- Raspberry Pi avec Raspberry Pi OS Desktop récent utilisant labwc, notamment Trixie (Debian 13). Les composants nécessaires doivent être disponibles dans les dépôts de la version installée.
- Écran tactile compatible avec la configuration DSI prévue.
- Compte utilisateur `tourainetech`, créé avec Raspberry Pi Imager.
- Connexion Internet initiale pour télécharger le script et les paquets (Ethernet recommandé).
- Partition `/boot/firmware` montée avec des fichiers `config.txt` et `cmdline.txt` non vides.
- Au minimum 1 Gio d’espace libre et 10 000 inodes disponibles sur le système de fichiers de `/var/lib/dpkg` ; prévoir davantage pour les mises à jour.
- Alimentation stable et carte SD en bon état.

## Installation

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

La restauration de dpkg a été testée sur des bases de test saines et corrompues, avec sauvegardes ordinaires et compressées. L'installation complète doit être validée sur un Raspberry Pi avant un déploiement sur tous les timers.

## Projet

Développé pour les conférences TouraineTech.

- Site : https://touraine.tech
- Dépôt : https://github.com/TouraineTech/TouraineTechTimer
