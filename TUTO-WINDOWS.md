# Tuto Windows : installer GPS Local depuis un PC

Ce guide est pour les personnes qui ont un **PC Windows 10 ou 11** et pas de Mac. Le PC sert à deux choses :

- installer l'app sur l'iPhone ;
- créer **une seule fois** le fichier `GPSLocal-iPhone.plist`.

Ensuite, GPS Local fonctionne sur l'iPhone sans le PC.

## Ce qu'il te faut

- Un PC Windows 10 ou 11 (64 bits).
- Un câble USB pour brancher l'iPhone.
- Un iPhone sous iOS 17 ou plus récent.
- Un identifiant Apple (un compte gratuit suffit).

---

## Étape 1 : installer les logiciels Apple et Sideloadly

1. Va sur **[sideloadly.io](https://sideloadly.io)** et télécharge **Sideloadly** pour Windows.
2. Sideloadly a besoin d'**iTunes** et d'**iCloud** dans leurs versions téléchargées depuis le site d'Apple, **pas** celles du Microsoft Store. Le site de Sideloadly donne les liens. Si tu as déjà les versions du Microsoft Store, désinstalle-les d'abord.
3. Installe iTunes, iCloud, puis Sideloadly. Redémarre le PC.

iTunes installe aussi le service **Apple Mobile Device**. L'outil `gpslocal-pair` en a besoin à l'étape 4.

## Étape 2 : se fier au PC

1. Branche l'iPhone au PC avec le câble et déverrouille-le.
2. Ouvre **iTunes**.
3. Sur l'iPhone, touche **Se fier**, puis entre ton code.
4. Dans iTunes, l'icône de l'iPhone apparaît en haut à gauche : la connexion marche.

## Étape 3 : installer GPS Local

1. Télécharge **`GPSLocal.ipa`** depuis la [dernière release](../../releases/latest).
2. Ouvre **Sideloadly** et glisse `GPSLocal.ipa` dans la fenêtre.
3. Vérifie que ton iPhone est sélectionné. Entre ton identifiant Apple, puis clique sur **Start**. Sideloadly te demande ensuite ton mot de passe Apple.
4. Sur l'iPhone, ouvre **Réglages › Général › VPN et gestion de l'appareil**, touche ton identifiant Apple, puis **Faire confiance**.
5. Active le **Mode développeur** : **Réglages › Confidentialité et sécurité › Mode développeur**. L'iPhone redémarre ; confirme avec **Activer**.
   - Si l'option n'apparaît pas, c'est que l'étape 3 n'est pas terminée : elle s'affiche une fois que l'app est installée.

Avec un compte Apple gratuit, l'app expire au bout de 7 jours. Il suffit de refaire l'étape 3 ; tes réglages sont gardés.

## Étape 4 : créer `GPSLocal-iPhone.plist`

1. Garde l'iPhone **branché et déverrouillé**.
2. Télécharge **`gpslocal-pair-windows.zip`** depuis la [dernière release](../../releases/latest). Il arrive dans ton dossier **Téléchargements**.
3. Fais un clic droit sur le bouton **Démarrer**, puis choisis **Terminal** (ou **Windows PowerShell**).
4. Copie-colle ces lignes dans la fenêtre, puis appuie sur **Entrée** :

   ```powershell
   cd $HOME\Downloads
   Expand-Archive .\gpslocal-pair-windows.zip -DestinationPath .\gpslocal-pair -Force
   Unblock-File .\gpslocal-pair\gpslocal-pair.exe
   .\gpslocal-pair\gpslocal-pair.exe
   ```

   `Unblock-File` évite le blocage de Windows (« Windows a protégé votre ordinateur »), car l'outil n'est pas signé.

5. Attends le message `OK : GPSLocal-iPhone.plist créé`. Ça prend de quelques secondes à 2 minutes. Si l'iPhone demande une confirmation, accepte-la.

Le fichier **`GPSLocal-iPhone.plist`** est maintenant dans ton dossier **Téléchargements**.

> ⚠️ **Ne partage jamais ce fichier** : il contient des clés privées qui donnent accès aux services développeur de ton iPhone. Ne l'envoie pas par e-mail ni sur une messagerie.

Chaque nouveau lancement de l'outil crée un nouvel appairage et rend l'ancien fichier inutilisable. Utilise toujours le dernier fichier créé.

## Étape 5 : mettre le fichier sur l'iPhone

Pas d'AirDrop sous Windows : passe par iTunes, avec le câble.

1. Dans **iTunes**, clique sur l'icône de l'iPhone, puis sur **Partage de fichiers** dans la colonne de gauche.
2. Clique sur **GPS Local**, puis **Ajouter un fichier…** et choisis `GPSLocal-iPhone.plist` dans Téléchargements.
3. Sur l'iPhone, ouvre **GPS Local** et touche **Importer GPSLocal-iPhone.plist**.
4. Dans la fenêtre qui s'ouvre, va dans **Parcourir › Sur mon iPhone › GPS Local** et touche le fichier.

Autre possibilité : si tu utilises **iCloud Drive** sur le PC, copie le fichier dans ton dossier iCloud Drive. Ensuite, choisis-le dans **Parcourir › iCloud Drive**.

## Étape 6 : utiliser GPS Local

1. Installe **LocalDevVPN** depuis l'App Store, ouvre-le et connecte-le. Déconnecte les autres VPN (Mullvad, Proton…).
2. Dans GPS Local, choisis un lieu : touche la carte ou fais une recherche.
3. Touche **Démarrer la simulation**. Accepte les autorisations **Réseau local** et **Localisation**.
4. **Déplacer ici** change la position. **Arrêter** rend la vraie position.

Tu peux débrancher l'iPhone du PC : il n'est plus nécessaire.

---

## Si ça ne marche pas (côté PC)

| Message de `gpslocal-pair` | Que faire |
|---|---|
| `connexion au service Apple Mobile Device` | iTunes n'est pas installé (ou c'est la version Microsoft Store). Réinstalle la version du site d'Apple et redémarre le PC. |
| `Aucun iPhone branché en USB` | Vérifie le câble, déverrouille l'iPhone et ouvre iTunes pour voir s'il est détecté. |
| `lecture de l'appairage` | L'iPhone ne fait pas encore confiance au PC : refais l'étape 2. |
| `appairage Remote Pairing` | Le Mode développeur n'est pas activé (étape 3.5), ou l'iPhone s'est verrouillé pendant l'opération. |
| `Expand-Archive` ne trouve pas le fichier | Le zip n'est pas dans Téléchargements : adapte le chemin après `cd`. |

Pour les erreurs dans l'app GPS Local, voir le tableau du [README](README.md#si-ça-ne-marche-pas).

L'outil Windows est compilé automatiquement par GitHub à partir du code de [`tools/gpslocal-pair`](tools/gpslocal-pair). Si tu rencontres un problème, ouvre une *issue* en copiant le message affiché, **sans** joindre ton fichier `.plist`.
