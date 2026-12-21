## GPS Local 1.1.0

**Corrections**
- L'outil Mac **`gpslocal-pair-macos.zip`** est de nouveau dans chaque release (il manquait depuis la 1.0.2 alors que le README renvoie vers la dernière release).
- **Déplacer ici** après une coupure du tunnel : l'app se reconnecte au lieu d'afficher une erreur.
- Reconnexion automatique complète : si l'iPhone a redémarré, l'image développeur est remontée avant de relancer la simulation.
- Reconnexion immédiate au retour dans l'app, sans attendre 30 secondes.
- Plus de conflit entre la reconnexion automatique et les boutons (double appui, arrêt pendant une reconnexion).
- Avertissement si la localisation est refusée à GPS Local (sans elle, iOS ferme l'app en arrière-plan et rétablit la vraie position).
- Message clair quand l'iPhone ne reconnaît plus le fichier d'appairage, ou quand l'image développeur ne se télécharge pas.
- Espaces ignorés dans l'IP et la recherche d'adresse.
- La version affichée dans l'app correspond à celle de la release.
- L'app, l'outil Mac et l'outil Windows sont compilés avec la même version d'idevice ; chaque release a ses propres notes.

**Installation**
- Télécharge **GPSLocal.ipa** ci-dessous et installe-la avec **Sideloadly**, **AltStore** ou [Sideload Local](https://github.com/OOO0OOOOOOOOO0OOOOOOOOOO0/sideload-local).
- Sur l'iPhone : Réglages › Général › VPN et gestion de l'appareil › fais confiance à ton identifiant Apple.
- Fichier d'appairage : `gpslocal-pair-macos.zip` (Mac) ou `gpslocal-pair-windows.zip` (PC), voir le README.

Nécessite **LocalDevVPN** connecté (10.7.0.1).
