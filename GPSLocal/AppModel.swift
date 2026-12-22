import Foundation
import CoreLocation

@MainActor
final class AppModel: ObservableObject {
    /// Partagé avec les raccourcis Siri.
    static let shared = AppModel()
    private(set) lazy var movement = Movement(model: self)

    @Published var latitude: Double = UserDefaults.standard.object(forKey: "lat") as? Double ?? 48.8584
    @Published var longitude: Double = UserDefaults.standard.object(forKey: "lon") as? Double ?? 2.2945
    @Published var deviceIP: String = { let saved = UserDefaults.standard.string(forKey: "ip"); return (saved == nil || saved == "10.7.1.1") ? "10.7.0.1" : saved! }()
    @Published private(set) var hasPairing = PairingStore.load() != nil
    @Published private(set) var isActive = false
    @Published private(set) var isBusy = false
    @Published private(set) var log: [String] = JournalFile.shared.tail(200)
    /// Dernière erreur, avec le conseil qui va avec (carte de statut). Effacée au prochain succès.
    @Published private(set) var errorMessage: String?
    /// Lieux favoris (nommés) et positions récentes.
    @Published private(set) var favorites: [Place] = PlaceStore.load("favorites")
    @Published private(set) var history: [Place] = PlaceStore.load("history")
    /// Notes de la mise à jour qui vient d'être installée.
    @Published var whatsNew: WhatsNew?
    /// Fenêtre « Connexion impossible : Wi‑Fi requis ».
    @Published var wifiPrompt = false
    /// Simulation en cours mais connexion perdue sans Wi‑Fi : elle reprend au retour du Wi‑Fi.
    @Published private(set) var waitingWiFi = false
    private var wifiObserver: NSObjectProtocol?

    init() {
        // Premier lancement d'une version plus récente : on montre ses notes, une seule fois.
        let now = Self.version
        if let previous = UserDefaults.standard.string(forKey: "lastSeenVersion"), ReleaseNotes.isNewer(now, than: previous) {
            let notes = ReleaseNotes.between(previous, and: now)
            if !notes.isEmpty { whatsNew = WhatsNew(from: previous, to: now, notes: notes) }
        }
        if UserDefaults.standard.string(forKey: "lastSeenVersion") != now {
            // La recherche de ports des versions 1.3.1 à 1.3.3 a pu retenir un mauvais port.
            UserDefaults.standard.removeObject(forKey: "rpPort")
        }
        UserDefaults.standard.set(now, forKey: "lastSeenVersion")
        // Le Wi‑Fi revient : on relance une simulation coupée.
        _ = NetworkMonitor.shared
        wifiObserver = NotificationCenter.default.addObserver(forName: .wifiCameBack, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive, self.waitingWiFi else { return }
                self.append("Wi‑Fi revenu : reprise de la simulation…")
                await self.refreshNow()
            }
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        append("──── démarrage (GPS Local \(now), iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)) ────")
    }

    // MARK: - Favoris et récents

    func addFavorite(name: String, at c: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = Place(name: trimmed.isEmpty ? String(format: "%.5f, %.5f", c.latitude, c.longitude) : trimmed,
                          latitude: c.latitude, longitude: c.longitude)
        favorites.removeAll { $0.distance(to: c) < 15 }
        favorites.insert(place, at: 0)
        PlaceStore.save(favorites, "favorites")
        append("Favori ajouté : \(place.name)")
        GPSLocalShortcuts.updateAppShortcutParameters()
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        PlaceStore.save(favorites, "favorites")
        GPSLocalShortcuts.updateAppShortcutParameters()
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        favorites.move(fromOffsets: source, toOffset: destination)
        PlaceStore.save(favorites, "favorites")
    }

    func clearHistory() {
        history = []
        PlaceStore.save(history, "history")
    }

    /// Garde la position dans les récents (15 au plus, sans doublon à moins de 30 m), avec un nom lisible.
    private func remember(_ c: CLLocationCoordinate2D) {
        history.removeAll { $0.distance(to: c) < 30 }
        let place = Place(name: String(format: "%.5f, %.5f", c.latitude, c.longitude), latitude: c.latitude, longitude: c.longitude)
        history.insert(place, at: 0)
        if history.count > 15 { history.removeLast(history.count - 15) }
        PlaceStore.save(history, "history")
        let id = place.id
        Task {
            let name = await PlaceNamer.name(for: c)
            guard let i = history.firstIndex(where: { $0.id == id }) else { return }
            history[i].name = name
            PlaceStore.save(history, "history")
        }
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var repository: String { Bundle.main.object(forInfoDictionaryKey: "GLRepository") as? String ?? "" }
    static var author: String { String(repository.split(separator: "/").first ?? "") }

    private let simulator = LocationSimulator()
    private let keepAlive = KeepAlive()
    private var refreshTask: Task<Void, Never>?
    /// Appairage gardé en mémoire le temps de la simulation : iPhone verrouillé, iOS
    /// interdit de lire le fichier (protection complète) et la reconnexion échouait.
    private var activePairing: DevicePairing?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func append(_ line: String) {
        let stamped = JournalFile.stamp(line)
        log.append(stamped)
        if log.count > 200 { log.removeFirst(log.count - 200) }
        JournalFile.shared.append(stamped)
    }

    func clearLog() {
        JournalFile.shared.clear()
        log = []
        append("Journal effacé.")
    }

    /// Passage au premier plan ou en arrière-plan : utile pour comprendre une coupure.
    func appMoved(toForeground: Bool) {
        if isActive { append(toForeground ? "App au premier plan." : "App en arrière-plan, simulation active.") }
    }

    func importPairing(_ url: URL) {
        do {
            pairingChanged(try PairingStore.save(from: url), "importé")
        } catch {
            append("Erreur : \(error.localizedDescription)")
        }
    }

    /// Fichier créé sur l'iPhone (écran « Créer le fichier »).
    func savePairing(_ data: Data) throws {
        pairingChanged(try PairingStore.save(data), "créé sur l'iPhone")
    }

    private func pairingChanged(_ pairing: DevicePairing, _ how: String) {
        UserDefaults.standard.removeObject(forKey: "rpPort")
        hasPairing = true
        if isActive { activePairing = pairing }
        append("Fichier d'appairage \(how) (port \(pairing.port)).")
    }

    /// Pose le pin à cet endroit et y met la position (appui long, recherche).
    func moveTo(_ c: CLLocationCoordinate2D) async {
        guard !isBusy else { return }
        movement.stop()
        latitude = c.latitude
        longitude = c.longitude
        await apply()
    }

    /// Petit déplacement d'un trajet ou du joystick : pas de journal ni d'ajout aux récents.
    func push(_ c: CLLocationCoordinate2D) async -> Bool {
        guard isActive, !isBusy, !waitingWiFi else { return false }
        latitude = c.latitude
        longitude = c.longitude
        do {
            try await simulator.update(latitude: c.latitude, longitude: c.longitude)
            return true
        } catch {
            await refreshNow() // reconnecte et remet cette position
            return errorMessage == nil && !waitingWiFi
        }
    }

    /// Attend la fin d'une connexion en cours (30 s au plus).
    func waitUntilFree() async {
        for _ in 0..<60 where isBusy { try? await Task.sleep(for: .milliseconds(500)) }
    }

    /// Démarre la simulation, ou déplace la position si elle tourne déjà.
    func apply() async {
        guard !isBusy else { return }
        movement.stop()
        guard CLLocationCoordinate2DIsValid(coordinate) else { append("Coordonnées invalides."); return }
        guard let pairing = PairingStore.load() else {
            append("Ajoute d'abord le fichier d'appairage (Réglages).")
            errorMessage = "Ajoute le fichier d'appairage dans Réglages pour commencer."
            return
        }
        isBusy = true
        defer { isBusy = false }
        save()

        do {
            if isActive {
                do {
                    try await simulator.update(latitude: latitude, longitude: longitude)
                    append(String(format: "Position déplacée : %.6f, %.6f", latitude, longitude))
                    errorMessage = nil
                    remember(coordinate)
                    return
                } catch {
                    append("Connexion perdue (\(error.localizedDescription)), reconnexion…") // puis on repart de zéro ci-dessous
                }
            }
            // LocalDevVPN ne marche qu'en Wi‑Fi : inutile d'essayer sans.
            guard NetworkMonitor.shared.wifi else {
                append("Erreur : " + WiFi.required)
                errorMessage = WiFi.required
                wifiPrompt = true
                return
            }
            try await connectAndStart(pairing)
            waitingWiFi = false
            isActive = true
            activePairing = pairing
            keepAlive.start()
            if keepAlive.isDenied {
                append("→ Localisation refusée pour GPS Local : en arrière-plan, iOS fermera l'app et rétablira la vraie position. Autorise-la dans Réglages › GPS Local › Position.")
            }
            startRefresh()
            errorMessage = nil
            remember(coordinate)
            append(String(format: "Position simulée : %.6f, %.6f", latitude, longitude))
        } catch {
            await simulator.disconnect()
            report(error)
        }
    }

    /// Tunnel, image développeur (remontée si l'iPhone a redémarré), puis simulation.
    private func connectAndStart(_ pairing: DevicePairing) async throws {
        append("Ouverture du tunnel Remote Pairing…")
        try await openTunnel(pairing)
        append("Vérification de l'image développeur…")
        if !(try await simulator.isDeveloperImageMounted()) {
            let files = try await DeveloperImageStore.load(log: { [weak self] in self?.append($0) })
            append("Montage de l'image développeur…")
            try await simulator.mountDeveloperImage(files: files, ecid: pairing.ecid)
            try await openTunnel(pairing) // pour voir les services de l'image
        }
        append("Connexion aux services développeur…")
        try await simulator.startSimulation(latitude: latitude, longitude: longitude)
    }

    /// Ouvre le tunnel sur le port connu ; s'il ne répond plus, essaie les
    /// ports Remote Pairing annoncés par Bonjour et retient celui qui marche.
    private func openTunnel(_ pairing: DevicePairing) async throws {
        let known = UInt16(exactly: UserDefaults.standard.integer(forKey: "rpPort")).flatMap { $0 == 0 ? nil : $0 } ?? pairing.port
        do {
            try await simulator.connect(ip: deviceIP, port: known, remotePairing: pairing.remotePairing)
            return
        } catch {
            let firstError = error
            let others = await RemotePairingDiscovery.ports().filter { $0 != known }
            for port in others {
                append("Essai du port \(port)…")
                if (try? await simulator.connect(ip: deviceIP, port: port, remotePairing: pairing.remotePairing)) != nil {
                    UserDefaults.standard.set(Int(port), forKey: "rpPort")
                    return
                }
            }
            throw firstError
        }
    }

    private func report(_ error: Error) {
        let text = error.localizedDescription
        append("Erreur : \(text)")
        let hint: String?
        if text.contains("PermissionDenied") || text.contains("not permitted") {
            hint = "Autorise GPS Local dans Réglages › Confidentialité et sécurité › Réseau local, puis réessaie."
        } else if text.contains("Adresse IP invalide") {
            hint = "Dans Réglages › Connexion, mets l'adresse du tunnel LocalDevVPN : 10.7.0.1."
        } else if ["timedout", "timed out", "unreachable", "refused", "reset", "broken pipe", "not connected"].contains(where: { text.lowercased().contains($0) }) {
            hint = "Vérifie que LocalDevVPN est connecté (adresse 10.7.0.1). Si c'est le cas, coupe-le et rallume-le, puis réessaie."
        } else if text.contains("Tunnel Remote Pairing") {
            hint = "Connexion à l'iPhone impossible. Coupe et rallume LocalDevVPN, puis réessaie. Seulement si ça continue (après une réinitialisation de l'iPhone par exemple) : recrée le fichier d'appairage dans Réglages (iOS 27 ou plus), ou avec gpslocal-pair sur un ordinateur."
        } else if text.contains("Montage") || text.contains("badServerResponse") || text.contains("NSURLErrorDomain") {
            hint = "L'image développeur n'a pas pu être téléchargée ou montée : vérifie la connexion Internet et que le Mode développeur est activé."
        } else {
            hint = nil
        }
        if let hint { append("→ " + hint) }
        errorMessage = hint ?? text
    }

    func stop() async {
        guard !isBusy else { return }
        movement.stop()
        refreshTask?.cancel()
        refreshTask = nil
        isBusy = true
        await simulator.stop()
        keepAlive.stop()
        isActive = false
        waitingWiFi = false
        activePairing = nil
        isBusy = false
        errorMessage = nil
        append("Simulation arrêtée, vraie position rétablie.")
    }

    /// Renvoie la position toutes les 30 s : garde la connexion active et
    /// la rouvre si le tunnel a sauté (VPN coupé, verrouillage…).
    private func startRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                let before = Date()
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                let elapsed = Int(Date().timeIntervalSince(before))
                if elapsed > 45 { self.append("App mise en pause par iOS : \(elapsed) s depuis le dernier envoi au lieu de 30.") }
                await self.refreshNow()
            }
        }
    }

    /// Renvoie la position tout de suite et reconnecte si besoin (retour au premier plan, minuterie).
    func refreshNow() async {
        guard isActive, !isBusy else { return }
        do {
            try await simulator.update(latitude: latitude, longitude: longitude)
        } catch {
            // Sans Wi‑Fi, LocalDevVPN ne marche pas : on attend le Wi‑Fi au lieu d'essayer toutes les 30 s.
            guard NetworkMonitor.shared.wifi else {
                if !waitingWiFi { append("Connexion perdue (\(error.localizedDescription)) : en attente du Wi‑Fi.") }
                waitingWiFi = true
                errorMessage = WiFi.waiting
                return
            }
            append("Connexion perdue (\(error.localizedDescription)), reconnexion…")
            guard let pairing = activePairing ?? PairingStore.load() else {
                append("Erreur : fichier d'appairage illisible, pas de reconnexion possible. Nouvel essai dans 30 s.")
                return
            }
            isBusy = true
            defer { isBusy = false }
            do {
                try await connectAndStart(pairing)
                errorMessage = nil
                waitingWiFi = false
                append("Reconnecté.")
            } catch {
                await simulator.disconnect()
                report(error)
                append("Nouvel essai dans 30 s.")
            }
        }
    }

    func save() {
        deviceIP = deviceIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if deviceIP.isEmpty { deviceIP = "10.7.0.1" }
        UserDefaults.standard.set(latitude, forKey: "lat")
        UserDefaults.standard.set(longitude, forKey: "lon")
        UserDefaults.standard.set(deviceIP, forKey: "ip")
    }
}
