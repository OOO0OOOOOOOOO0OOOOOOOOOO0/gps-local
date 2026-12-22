## GPS Local 1.3.5

**Nouveau**
- Le journal est enregistré dans un fichier : il reste après la fermeture de l'app (Réglages › Journal, bouton de partage ou « Effacer »).
- Il note la cause de chaque coupure, les mises en pause par iOS et les passages en arrière-plan.
- Il reste sur l'iPhone. Il contient les positions simulées, mais pas le fichier d'appairage.

**Correction**
- iPhone verrouillé, GPS Local ne pouvait pas relire le fichier d'appairage et ne se reconnectait pas avant le déverrouillage. Il le garde maintenant en mémoire pendant la simulation ; le fichier reste protégé comme avant.

**Installation** : `GPSLocal.ipa` avec [Sideload Local](https://github.com/y331z/sideload-local), Sideloadly ou AltStore. Nécessite **LocalDevVPN** connecté (10.7.0.1).
