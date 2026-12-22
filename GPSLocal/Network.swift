import Foundation
import Network
import UIKit

/// État du réseau, suivi en continu. LocalDevVPN ne marche qu'en Wi‑Fi : sans Wi‑Fi,
/// impossible de démarrer la simulation ; une simulation coupée reprend au retour du Wi‑Fi.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    /// Connecté à un réseau Wi‑Fi (vrai au démarrage, le temps qu'iOS réponde).
    @Published private(set) var wifi = true
    /// Accès à Internet (Wi‑Fi ou données mobiles).
    @Published private(set) var online = true
    /// Données mobiles disponibles.
    @Published private(set) var cellular = false

    private let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let anyMonitor = NWPathMonitor()
    private let cellMonitor = NWPathMonitor(requiredInterfaceType: .cellular)
    private let queue = DispatchQueue(label: "network-monitor")

    private init() {
        wifiMonitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            Task { @MainActor in NetworkMonitor.shared.set(wifi: ok) }
        }
        anyMonitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            Task { @MainActor in NetworkMonitor.shared.online = ok }
        }
        cellMonitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            Task { @MainActor in NetworkMonitor.shared.cellular = ok }
        }
        wifiMonitor.start(queue: queue)
        anyMonitor.start(queue: queue)
        cellMonitor.start(queue: queue)
    }

    private func set(wifi value: Bool) {
        let came = value && !wifi
        wifi = value
        if came { NotificationCenter.default.post(name: .wifiCameBack, object: nil) }
    }

    /// Texte court de l'état (écran Connexion, bannière).
    var summary: String {
        if wifi { return "Wi‑Fi" }
        if cellular { return "Données mobiles" }
        return online ? "Connecté" : "Hors ligne"
    }

    /// Ouvre les réglages Wi‑Fi d'iOS (ou ceux de l'app si iOS refuse le lien direct).
    static func openWiFiSettings() {
        let fallback = URL(string: UIApplication.openSettingsURLString)!
        if let url = URL(string: "App-Prefs:WIFI") {
            UIApplication.shared.open(url) { ok in if !ok { UIApplication.shared.open(fallback) } }
        } else {
            UIApplication.shared.open(fallback)
        }
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

extension Notification.Name {
    /// L'iPhone vient de se connecter à un Wi‑Fi.
    static let wifiCameBack = Notification.Name("GLWiFiCameBack")
}

/// Messages liés au Wi‑Fi.
enum WiFi {
    static let required = "Wi‑Fi requis : LocalDevVPN ne marche qu'en Wi‑Fi. Connecte l'iPhone à un réseau Wi‑Fi, puis réessaie."
    static let waiting = "Connexion à l'iPhone perdue : en attente du Wi‑Fi. La simulation reprendra toute seule dès que l'iPhone sera en Wi‑Fi."
}
