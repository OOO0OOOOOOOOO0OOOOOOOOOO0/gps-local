import Foundation
import CoreLocation

@MainActor
final class AppModel: ObservableObject {
    @Published var latitude: Double = UserDefaults.standard.object(forKey: "lat") as? Double ?? 48.8584
    @Published var longitude: Double = UserDefaults.standard.object(forKey: "lon") as? Double ?? 2.2945
    @Published var deviceIP: String = { let saved = UserDefaults.standard.string(forKey: "ip"); return (saved == nil || saved == "10.7.1.1") ? "10.7.0.1" : saved! }()
    @Published private(set) var hasPairing = PairingStore.load() != nil
    @Published private(set) var isActive = false
    @Published private(set) var isBusy = false
    @Published private(set) var log: [String] = []
    /// Dernière erreur, avec le conseil qui va avec (carte de statut). Effacée au prochain succès.
    @Published private(set) var errorMessage: String?
    /// Lieux favoris (nommés) et positions récentes.
    @Published private(set) var favorites: [Place] = PlaceStore.load("favorites")
    @Published private(set) var history: [Place] = PlaceStore.load("history")
    /// Notes de la mise à jour qui vient d'être installée.
    @Published var whatsNew: WhatsNew?

    init() {
        // Premier lancement d'une version plus récente : on montre ses notes, une seule fois.
        let now = Self.version
        if let previous = UserDefaults.standard.string(forKey: "lastSeenVersion"), ReleaseNotes.isNewer(now, than: previous) {
            let notes = ReleaseNotes.between(previous, and: now)
            if !notes.isEmpty { whatsNew = WhatsNew(from: previous, to: now, notes: notes) }
        }
        UserDefaults.standard.set(now, forKey: "lastSeenVersion")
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
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        PlaceStore.save(favorites, "favorites")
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

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func append(_ line: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        log.append("\(time)  \(line)")
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }

    func importPairing(_ url: URL) {
        do {
            let pairing = try PairingStore.save(from: url)
            UserDefaults.standard.removeObject(forKey: "rpPort")
            hasPairing = true
            append("Fichier d'appairage importé (port \(pairing.port)).")
        } catch {
            append("Erreur : \(error.localizedDescription)")
        }
    }

    /// Pose le pin à cet endroit et y met la position (appui long, recherche).
    func moveTo(_ c: CLLocationCoordinate2D) async {
        latitude = c.latitude
        longitude = c.longitude
        await apply()
    }

    /// Démarre la simulation, ou déplace la position si elle tourne déjà.
    func apply() async {
        guard !isBusy else { return }
        guard CLLocationCoordinate2DIsValid(coordinate) else { append("Coordonnées invalides."); return }
        guard let pairing = PairingStore.load() else {
            append("Importe d'abord le fichier GPSLocal-iPhone.plist.")
            errorMessage = "Importe GPSLocal-iPhone.plist dans Réglages pour commencer."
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
                    append("Connexion perdue, reconnexion…") // puis on repart de zéro ci-dessous
                }
            }
            try await connectAndStart(pairing)
            isActive = true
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
        // LocalDevVPN ne marche qu'en Wi‑Fi : on le dit tout de suite au lieu de chercher.
        if !(await WiFi.isConnected()) {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: WiFi.message])
        }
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
            // Pas de Bonjour (données mobiles, pas de Wi‑Fi) : on cherche le port à travers le tunnel.
            let text = firstError.localizedDescription
            guard text.contains("Refused") || text.contains("refused") else { throw firstError }
            append("Port \(known) fermé : recherche du port de l'iPhone à travers le tunnel…")
            let open = await PortScanner.openPorts(host: deviceIP, skip: Set(others + [known]))
            append(open.isEmpty ? "Aucun port ouvert trouvé." : "Port(s) ouvert(s) : \(open.map(String.init).joined(separator: ", "))")
            for port in open.prefix(4) {
                append("Essai du port \(port)…")
                if (try? await simulator.connect(ip: deviceIP, port: port, remotePairing: pairing.remotePairing)) != nil {
                    UserDefaults.standard.set(Int(port), forKey: "rpPort")
                    append("Port de l'iPhone retrouvé : \(port).")
                    return
                }
            }
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "PortIntrouvable : LocalDevVPN est connecté, mais l'iPhone n'écoute sur aucun port d'appairage."])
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
        } else if text.contains("Pas de Wi‑Fi") {
            hint = WiFi.message
        } else if text.contains("PortIntrouvable") {
            hint = "LocalDevVPN marche, mais le service d'appairage de l'iPhone ne répond pas. Active le Wi‑Fi dans le Centre de contrôle (même sans réseau), relance LocalDevVPN puis réessaie."
        } else if text.contains("TimedOut") || text.contains("nreachable") || text.contains("ConnectionRefused") {
            hint = "Vérifie que LocalDevVPN est connecté (adresse 10.7.0.1)."
        } else if text.contains("Tunnel Remote Pairing") {
            hint = "L'iPhone ne reconnaît plus GPSLocal-iPhone.plist (réinitialisation, mise à jour, autre ordinateur). Branche-le au Mac ou au PC, touche « Se fier », recrée le fichier avec gpslocal-pair et réimporte-le."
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
        refreshTask?.cancel()
        refreshTask = nil
        isBusy = true
        await simulator.stop()
        keepAlive.stop()
        isActive = false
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
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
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
            guard let pairing = PairingStore.load() else { return }
            isBusy = true
            defer { isBusy = false }
            append("Connexion perdue, reconnexion…")
            do {
                try await connectAndStart(pairing)
                errorMessage = nil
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
