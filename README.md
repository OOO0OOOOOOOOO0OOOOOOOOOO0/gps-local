<p align="center"><img src="Support/AppIcon-1024.png" width="128" alt="Icône GPS Local"></p>

# GPS Local

Simule la position GPS de ton iPhone **depuis l'iPhone lui-même**, sans ordinateur branché et sans jailbreak.

GPS Local fait sur l'iPhone ce que fait `pymobiledevice3 developer dvt simulate-location set` sur un ordinateur. Il utilise le service de simulation de position des outils développeur d'Apple. La position simulée s'applique à **tout l'iPhone**, donc à toutes les apps, tant que GPS Local reste ouvert ou en arrière-plan.

**[⬇️ Télécharger la dernière version](../../releases/latest)** · **[🪟 Tuto pour Windows](TUTO-WINDOWS.md)**

## Ce qu'il te faut

| | |
|---|---|
| iPhone | iOS 17 ou plus récent (testé sur iOS 27.3), **Mode développeur** activé (Réglages › Confidentialité et sécurité › Mode développeur) |
| **LocalDevVPN** | Gratuit, à chercher sur l'App Store ([code source](https://github.com/jkcoxson/LocalDevVPN)). Il crée le tunnel local qui permet à l'app de parler à l'iPhone. |
| Un Mac ou un PC Windows | Inutile sur iOS 27 ou plus. Sinon **une seule fois**, pour créer le fichier `GPSLocal-iPhone.plist` (voir plus bas). Sur Windows, suis le [tuto Windows](TUTO-WINDOWS.md). |
| [Sideloadly](https://sideloadly.io) ou AltStore | Pour installer l'IPA, qui n'est pas signée. |

## 1. Installer l'app

1. Télécharge **`GPSLocal.ipa`** depuis la [dernière release](../../releases/latest).
2. Ouvre Sideloadly, branche l'iPhone, glisse `GPSLocal.ipa` dedans, entre ton identifiant Apple et clique sur **Start**.
3. Sur l'iPhone : Réglages › Général › VPN et gestion de l'appareil › fais confiance à ton identifiant Apple.

Avec un compte Apple gratuit, l'app doit être réinstallée tous les 7 jours (même procédure, sans perdre tes réglages).

## 2. Obtenir le fichier `GPSLocal-iPhone.plist`

**Sur iOS 27 ou plus, pas besoin d'ordinateur** : dans GPS Local, Réglages › **Créer le fichier sur cet iPhone**, et suis les étapes. Sinon, utilise un ordinateur :

L'app a besoin d'un fichier d'appairage pour avoir le droit d'utiliser les outils développeur de l'iPhone. Il se crée **une seule fois**, sur un Mac (Intel ou Apple Silicon) ou un PC Windows, avec l'outil `gpslocal-pair` fourni dans la release.

> 🪟 **Sur Windows**, suis plutôt le [tuto Windows](TUTO-WINDOWS.md) pas à pas.

Sur Mac :

1. **Branche l'iPhone au Mac en USB** et déverrouille-le.
   - Si c'est la première fois : ouvre le **Finder**, clique sur l'iPhone dans la barre latérale, puis touche **Se fier** sur l'iPhone et entre ton code.
2. Vérifie que le **Mode développeur** est activé sur l'iPhone.
3. Télécharge **`gpslocal-pair-macos.zip`** depuis la [dernière release](../../releases/latest), puis ouvre le **Terminal** et lance :

   ```bash
   cd ~/Downloads && unzip -o gpslocal-pair-macos.zip && xattr -d com.apple.quarantine gpslocal-pair 2>/dev/null; ./gpslocal-pair
   ```

   La commande `xattr` évite le blocage « développeur non identifié » de macOS : l'outil n'est pas signé par Apple.
4. Laisse l'iPhone déverrouillé pendant que l'outil travaille (de quelques secondes à 2 minutes). Si l'iPhone demande une confirmation, accepte-la.
5. Quand le Terminal affiche `OK : GPSLocal-iPhone.plist créé`, le fichier est dans ton dossier **Téléchargements**.
6. Envoie-le sur l'iPhone par **AirDrop** (ou enregistre-le dans l'app Fichiers via iCloud Drive).

> ⚠️ **Ne partage jamais ce fichier.** Il contient des clés privées qui donnent accès aux services développeur de ton iPhone. Il ne marche que pour ton iPhone.

Pour recréer le fichier (après une restauration de l'iPhone ou « Réinitialiser localisation et confidentialité »), relance simplement `./gpslocal-pair`.

Chaque lancement de `gpslocal-pair` crée un nouvel appairage et **rend l'ancien fichier inutilisable** : réimporte toujours le dernier fichier créé dans GPS Local.

<details>
<summary>Plusieurs iPhone branchés, ou compiler l'outil soi-même</summary>

- Choisir l'iPhone et le nom du fichier : `./gpslocal-pair MonFichier.plist <UDID>`
- Compiler depuis les sources (il faut [Rust](https://rustup.rs)) : `tools/gpslocal-pair/build.sh`

</details>

## 3. Utiliser GPS Local

1. Mets l'iPhone **en Wi‑Fi** (LocalDevVPN ne marche pas en données mobiles), puis ouvre **LocalDevVPN** et connecte-le. Déconnecte les autres VPN (Mullvad, Proton…).
2. Ouvre **GPS Local**, va dans l'onglet **Réglages** et touche **Importer GPSLocal-iPhone.plist** (une seule fois).
3. Dans l'onglet **Carte**, garde le doigt **un court instant** (un quart de seconde) à l'endroit voulu : le pin se pose avec une vibration et ta position y est mise tout de suite. Tu peux aussi chercher un lieu en haut de la carte (même effet), ou taper des coordonnées précises dans Réglages.
   - La première fois, iOS demande l'accès au **réseau local** et à la **localisation** : accepte les deux.
   - Si l'image développeur n'est pas montée (par exemple après un redémarrage), l'app la télécharge et la monte toute seule. Il faut être connecté à Internet.
4. Un nouvel appui long déplace la position sans couper la connexion. **Arrêter** (en bas de la carte) rend la vraie position.
5. Le bouton **plein écran** (en haut à droite) cache tout sauf la carte ; l'appui long y marche aussi.
6. Le bouton **⭐** ouvre tes **favoris** et tes **positions récentes** ; le bouton **carte** change le style (standard, satellite, mixte).
7. Le bouton **Trajet** prépare un déplacement : garde le doigt sur la carte pour choisir l'arrivée (ou plusieurs étapes), choisis à pied, à vélo ou en voiture, puis **Partir**. Pause, boucle et aller-retour possibles. Le vélo suit les chemins piétons de Plans. Tu peux importer ou exporter un fichier **GPX**.
8. Le bouton **Joystick** déplace la position à la main, à la vitesse choisie.
9. Avec **Siri** : « Va à Maison avec GPS Local » (un de tes favoris) ou « Arrête la simulation avec GPS Local ».
7. Dans la recherche, tu peux aussi coller des **coordonnées** (`48.8584, 2.2945`) ou un **lien Google Maps / Plans**. Touche les coordonnées de la carte du bas pour les **copier**.

Le pin est **vert** quand la position est simulée, **rouge** sinon. En cas de problème, la carte du bas affiche l'erreur et quoi faire ; le détail est dans Réglages › Journal. Le journal est gardé sur l'iPhone après la fermeture de l'app ; il contient les positions simulées, et tu peux le partager ou l'effacer.

Si tu fermes GPS Local depuis le sélecteur d'apps, iOS rétablit la vraie position.

## Si ça ne marche pas

| Message dans le Journal | Que faire |
|---|---|
| `Operation not permitted` | Réglages › Confidentialité et sécurité › Réseau local › active GPS Local |
| `Tunnel Remote Pairing` : délai dépassé ou connexion refusée | LocalDevVPN n'est pas connecté, ou l'adresse dans *Appareil* n'est pas **10.7.0.1** |
| `Tunnel Remote Pairing` : vérification refusée | L'appairage a été révoqué : recrée `GPSLocal-iPhone.plist` avec `gpslocal-pair` |
| `Montage de l'image développeur` | Mode développeur désactivé, ou pas d'Internet |
| `C'est l'ancien fichier d'appairage` | Utilise `GPSLocal-iPhone.plist` créé par `gpslocal-pair`, pas un fichier `.mobiledevicepairing` |

## Comment ça marche

```
GPS Local ──TCP──> 10.7.0.1:49152 (remotepairingd, renvoyé vers l'iPhone par LocalDevVPN)
          ──TLS-PSK──> tunnel CoreDevice ──> RSD ──> DVT (instruments)
          ──> com.apple.instruments.server.services.LocationSimulation
```

Depuis iOS 27, lockdownd (port 62078) coupe ses services quand la connexion arrive par le réseau. GPS Local passe donc par **Remote Pairing**, le chemin qu'utilise Xcode pour le débogage sans fil. Si le port du service change, l'app le retrouve par Bonjour.

## Compiler l'app

```bash
./build_idevice.sh   # compile la bibliothèque idevice pour iPhone dans Vendor/ (Rust requis)
xcodebuild -project GPSLocal.xcodeproj -target GPSLocal -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```

Puis place `build/Release-iphoneos/GPSLocal.app` dans un dossier `Payload/` et compresse-le en `GPSLocal.ipa`.

## Crédits et licence

- [idevice](https://github.com/jkcoxson/idevice) par Jackson Coxson (licence MIT) : tout le protocole avec l'iPhone.
- [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) pour le tunnel local.
- Image développeur : [doronz88/DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage).

Code de GPS Local sous licence MIT (voir [LICENSE](LICENSE)). Utilise-le sur ton propre iPhone.
