## GPS Local 1.3.3

**Corrections**
- Depuis la 1.3.1, GPS Local demandait à tort de réimporter `GPSLocal-iPhone.plist` : la recherche de ports ajoutée en 1.3.1 dérangeait LocalDevVPN. Elle est retirée ; la connexion redevient celle de la 1.3.0.
- La simulation remarche en données mobiles comme en Wi‑Fi.
- Le conseil « recrée le fichier .plist » ne s'affiche plus qu'en dernier recours.

**Installation** : `GPSLocal.ipa` avec [Sideload Local](https://github.com/y331z/sideload-local), Sideloadly ou AltStore. Nécessite **LocalDevVPN** connecté (10.7.0.1).
