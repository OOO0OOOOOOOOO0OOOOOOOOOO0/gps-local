// gpslocal-pair : crée GPSLocal-iPhone.plist pour l'app GPS Local.
//
// Mac ou Windows. iPhone branché en USB, déverrouillé, et déjà « fié » à cet ordinateur.
// Sous Windows, il faut le service Apple Mobile Device (installé avec
// l'app « Appareils Apple » ou iTunes).
// Le fichier contient :
//   - un appairage Remote Pairing au nom d'hôte « GPSLocal » (clés privées !) ;
//   - l'ECID de l'iPhone (pour faire signer l'image développeur par Apple) ;
//   - le port du service Remote Pairing (49152 par défaut, l'app le retrouve
//     par Bonjour s'il change).
//
// Usage : gpslocal-pair [fichier_de_sortie] [UDID]
#include "idevice.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#define TRUST_HINT "ouvre l'app Appareils Apple (ou iTunes) et touche « Se fier » sur l'iPhone"
#else
#include <sys/stat.h>
#define TRUST_HINT "ouvre-le dans le Finder et touche « Se fier » sur l'iPhone"
#endif

#define HOST "GPSLocal"
#define DEFAULT_PORT 49152

static int fail(const char *step, IdeviceFfiError *e) {
  if (!e) return 0;
  fprintf(stderr, "Échec : %s : [%d] %s\n", step, e->code, e->message);
  idevice_error_free(e);
  return 1;
}

static void put_base64(FILE *f, const uint8_t *d, size_t n) {
  static const char t[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  for (size_t i = 0; i < n; i += 3) {
    uint32_t v = (uint32_t)d[i] << 16 | (i + 1 < n ? (uint32_t)d[i + 1] << 8 : 0) | (i + 2 < n ? d[i + 2] : 0);
    fputc(t[v >> 18 & 63], f);
    fputc(t[v >> 12 & 63], f);
    fputc(i + 1 < n ? t[v >> 6 & 63] : '=', f);
    fputc(i + 2 < n ? t[v & 63] : '=', f);
    if ((i / 3 + 1) % 17 == 0) fputc('\n', f);
  }
}

int main(int argc, char **argv) {
  const char *out = argc > 1 ? argv[1] : "GPSLocal-iPhone.plist";
  const char *want = argc > 2 ? argv[2] : NULL;
#ifdef _WIN32
  SetConsoleOutputCP(CP_UTF8);
#endif
  idevice_init_logger(getenv("GPSLOCAL_DEBUG") ? Debug : ErrorLevel, Disabled, NULL);

  // 1. Trouver l'iPhone branché en USB.
  UsbmuxdConnectionHandle *mux = NULL;
#ifdef _WIN32
  if (fail("connexion au service Apple Mobile Device (installe l'app Appareils Apple ou iTunes)",
           idevice_usbmuxd_new_default_connection(0, &mux))) return 1;
#else
  if (fail("connexion à usbmuxd", idevice_usbmuxd_new_default_connection(0, &mux))) return 1;
#endif
  UsbmuxdDeviceHandle **devices = NULL;
  int count = 0;
  if (fail("liste des appareils", idevice_usbmuxd_get_devices(mux, &devices, &count))) return 1;
  char *udid = NULL;
  uint32_t device_id = 0;
  for (int i = 0; i < count && !udid; i++) {
    if (idevice_usbmuxd_device_get_connection_type(devices[i]) != 1) continue; // USB uniquement
    char *u = idevice_usbmuxd_device_get_udid(devices[i]);
    if (u && (!want || !strcmp(u, want))) {
      udid = u;
      device_id = idevice_usbmuxd_device_get_device_id(devices[i]);
    } else if (u) {
      idevice_string_free(u);
    }
  }
  idevice_usbmuxd_device_list_free(devices, count);
  if (!udid) {
    fprintf(stderr, "Aucun iPhone branché en USB%s. Branche-le, déverrouille-le et réessaie.\n",
            want ? " avec cet UDID" : "");
    return 1;
  }
  printf("iPhone trouvé : %s\n", udid);

  // 2. Lire l'ECID avec l'appairage existant entre ce Mac et l'iPhone.
  IdevicePairingFile *record = NULL;
  if (fail("lecture de l'appairage (l'iPhone doit être « fié » à cet ordinateur : " TRUST_HINT ")",
           idevice_usbmuxd_get_pair_record(mux, udid, &record))) return 1;
  idevice_usbmuxd_connection_free(mux);

  UsbmuxdAddrHandle *addr = NULL;
  if (fail("adresse usbmuxd", idevice_usbmuxd_default_addr_new(&addr))) return 1;
  IdeviceProviderHandle *provider = NULL;
  if (fail("connexion USB", usbmuxd_provider_new(addr, 0, udid, device_id, HOST, &provider))) return 1;

  LockdowndClientHandle *lockdown = NULL;
  if (fail("connexion à lockdownd", lockdownd_connect(provider, &lockdown))) return 1;
  if (fail("session lockdownd", lockdownd_start_session(lockdown, record))) return 1;
  plist_t value = NULL;
  if (fail("lecture de l'ECID", lockdownd_get_value(lockdown, "UniqueChipID", NULL, &value))) return 1;
  uint64_t ecid = 0;
  plist_get_uint_val(value, &ecid);
  plist_free(value);
  lockdownd_client_free(lockdown);
  idevice_pairing_file_free(record);
  if (!ecid) { fprintf(stderr, "ECID introuvable.\n"); return 1; }

  // 3. Créer l'appairage Remote Pairing (comme Xcode pour le débogage sans fil).
  printf("Création de l'appairage Remote Pairing… (déverrouille l'iPhone ; "
         "s'il demande un code ou une confirmation, accepte)\n");
  RpPairingFileHandle *rp = NULL;
  if (fail("appairage Remote Pairing (le Mode développeur doit être activé)",
           tunnel_pair_usb(provider, HOST, NULL, NULL, &rp))) return 1;
  uint8_t *rp_data = NULL;
  uintptr_t rp_len = 0;
  if (fail("export de l'appairage", rp_pairing_file_to_bytes(rp, &rp_data, &rp_len))) return 1;

  // 4. Écrire le plist (lisible uniquement par toi : il contient des clés privées).
#ifndef _WIN32
  umask(077);
#endif
  FILE *f = fopen(out, "w");
  if (!f) { perror(out); return 1; }
  fprintf(f, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
             "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
             "<plist version=\"1.0\">\n<dict>\n"
             "\t<key>ECID</key>\n\t<integer>%llu</integer>\n"
             "\t<key>Format</key>\n\t<string>GPSLocal/1</string>\n"
             "\t<key>RemotePairing</key>\n\t<data>\n",
          (unsigned long long)ecid);
  put_base64(f, rp_data, rp_len);
  fprintf(f, "\n\t</data>\n"
             "\t<key>RemotePairingPort</key>\n\t<integer>%d</integer>\n"
             "\t<key>UDID</key>\n\t<string>%s</string>\n"
             "</dict>\n</plist>\n",
          DEFAULT_PORT, udid);
  fclose(f);
#ifndef _WIN32
  chmod(out, 0600);
#endif

  idevice_data_free(rp_data, rp_len);
  rp_pairing_file_free(rp);
  idevice_provider_free(provider);
  idevice_string_free(udid);
  printf("OK : %s créé. Envoie-le sur l'iPhone et importe-le dans GPS Local.\n", out);
  return 0;
}
