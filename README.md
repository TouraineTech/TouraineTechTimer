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
- Sauvegarde des fichiers de configuration modifiés.

## Prérequis

- Raspberry Pi avec Raspberry Pi OS Desktop (Bookworm ou Trixie, environnement labwc).
- Écran tactile compatible avec la configuration DSI prévue.
- Compte utilisateur `tourainetech`, créé avec Raspberry Pi Imager.
- Connexion Internet initiale pour télécharger le script et les paquets (Ethernet recommandé).

## Installation

Depuis le terminal du Raspberry Pi ou une session SSH, exécuter :

```bash
curl -fSL https://raw.githubusercontent.com/TouraineTech/TouraineTechTimer/master/install-tnt-timer.sh -o /tmp/install-tnt-timer.sh \
  && sudo bash /tmp/install-tnt-timer.sh TNTTimer1 \
  && sudo reboot
```

Remplacer `TNTTimer1` par le nom du timer (`TNTTimer2`, `TNTTimer3`, etc.).

Pendant l'installation, saisir le mot de passe du hotspot TouraineTech lorsqu'il est demandé. La saisie est masquée. Appuyer sur Entrée sans saisir de mot de passe permet d'ignorer la configuration Wi-Fi.

Après redémarrage, le Raspberry Pi se connecte automatiquement au hotspot lorsqu'il est disponible et lance Chromium en mode kiosque.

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

```bash
sudo nmcli --ask connection up TouraineTech-Hotspot
```

Si nécessaire, relancer le script et saisir le nouveau mot de passe pour actualiser le profil persistant.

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

### Redémarrer le timer

```bash
sudo reboot
```

## Mise à jour

Relancer la commande d'installation avec le nom du timer existant. Les fichiers de configuration concernés sont sauvegardés dans `/var/backups/tnt-timer/` avant modification. Ces sauvegardes peuvent contenir des secrets Wi-Fi : les conserver sur le Raspberry Pi avec un accès restreint.

## Projet

Développé pour les conférences TouraineTech.

- Site : https://touraine.tech
- Dépôt : https://github.com/TouraineTech/TouraineTechTimer
