import Foundation
import CoreLocation
import UIKit

@MainActor
final class AppModel: ObservableObject {
    @Published var latitude: Double = UserDefaults.standard.object(forKey: "lat") as? Double ?? 48.8584
    @Published var longitude: Double = UserDefaults.standard.object(forKey: "lon") as? Double ?? 2.2945
    @Published var deviceIP: String = { let saved = UserDefaults.standard.string(forKey: "ip"); return (saved == nil || saved == "10.7.1.1") ? "10.7.0.1" : saved! }()
    @Published private(set) var hasPairing = PairingStore.load() != nil
    @Published private(set) var isActive = false
    @Published private(set) var isBusy = false
    @Published private(set) var tailscaleInstalled = false
    @Published private(set) var log: [String] = []

    private let simulator = LocationSimulator()
    private let keepAlive = KeepAlive()
    private var refreshTask: Task<Void, Never>?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init() {
        tailscaleInstalled = UIApplication.shared.canOpenURL(URL(string: "tailscale://")!)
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

    /// Démarre la simulation, ou déplace la position si elle tourne déjà.
    func apply() async {
        guard CLLocationCoordinate2DIsValid(coordinate) else { append("Coordonnées invalides."); return }
        guard let pairing = PairingStore.load() else { append("Importe d'abord le fichier GPSLocal-iPhone.plist."); return }
        isBusy = true
        defer { isBusy = false }
        save()

        do {
            if isActive {
                try await simulator.update(latitude: latitude, longitude: longitude)
                append(String(format: "Position déplacée : %.6f, %.6f", latitude, longitude))
                return
            }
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
            isActive = true
            keepAlive.start()
            startRefresh()
            append(String(format: "Position simulée : %.6f, %.6f", latitude, longitude))
        } catch {
            await simulator.disconnect()
            report(error)
        }
    }

    /// Démarre le raccourci TS-Connect puis, si succès, lance le spoof après 1,5 s.
    /// En cas d'échec, logue et n' lance pas le spoof.
    /// Inclut un retry avec backoff croissant sur l'ouverture du tunnel Remote Pairing
    /// (le premier port peut timeout après un réveil / coupure VPN).
    func applyWithTailscale() async {
        await withCheckedContinuation { continuation in
            TailscaleShortcutManager.shared.runShortcut(named: "TS-Connect") { success in
                guard success else {
                    self.append("⚠️ Échec de TS-Connect : spoof annulé.")
                    continuation.resume()
                    return
                }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    await self.applyWithTunnelRetry(maxAttempts: 5)
                    continuation.resume()
                }
            }
        }
    }

    /// Relance `apply()` jusqu'à `maxAttempts` fois avec un backoff croissant
    /// (1s, 2s, 3s…) pour absorber les timeouts transitoires du tunnel.
    private func applyWithTunnelRetry(maxAttempts: Int) async {
        for attempt in 1...maxAttempts {
            do {
                try await self.apply()
                return
            } catch {
                if attempt >= maxAttempts {
                    self.append("⚠ Tunnel indisponible après \(maxAttempts) tentatives : \(error.localizedDescription)")
                    return
                }
                self.append("Tentative \(attempt) échouée, nouvel essai dans \(attempt)s…")
                try? await Task.sleep(for: .seconds(Double(attempt)))
            }
        }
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
        if text.contains("PermissionDenied") || text.contains("not permitted") {
            append("→ Autorise GPS Local dans Réglages › Confidentialité et sécurité › Réseau local, puis réessaie.")
        } else if text.contains("TimedOut") || text.contains("nreachable") || text.contains("ConnectionRefused") {
            append("→ Vérifie que LocalDevVPN est connecté (adresse 10.7.0.1).")
        } else if text.contains("Tunnel Remote Pairing") {
            append("→ Si l'iPhone a été réappairé ou réinitialisé, recrée GPSLocal-iPhone.plist depuis le Mac.")
        }
    }

    func stop() async {
        refreshTask?.cancel()
        refreshTask = nil
        isBusy = true
        await simulator.stop()
        keepAlive.stop()
        isActive = false
        isBusy = false
        append("Simulation arrêtée, vraie position rétablie.")
    }

    /// Arrête la simulation existante, puis déclenche le raccourci TS-Disconnect.
    func stopWithTailscale() async {
        await stop()
        await withCheckedContinuation { continuation in
            TailscaleShortcutManager.shared.runShortcut(named: "TS-Disconnect") { success in
                if success {
                    self.append("TS-Disconnect : tunnel Tailscale arrêté.")
                } else {
                    self.append("⚠️ Échec de TS-Disconnect.")
                }
                continuation.resume()
            }
        }
    }

    /// Lance l'app Tailscale pour activer/désactiver le tunnel.
    /// Tailscale n'expose pas de lien profond pour basculer le tunnel
    /// (position de sécurité), donc on ouvre l'app sur son écran principal
    /// où l'utilisateur peut l'activer d'une touche. Si Tailscale n'est pas
    /// installé, on ouvre sa page sur l'App Store.
    func activateTailscale() {
        guard let url = URL(string: "tailscale://") else { return }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url) { success in
                if success {
                    self.append("Tailscale lancé.")
                } else {
                    self.append("Impossible de lancer Tailscale.")
                }
            }
        } else if let appStore = URL(string: "https://apps.apple.com/app/tailscale/id1470499037") {
            UIApplication.shared.open(appStore) { success in
                if success {
                    self.append("Tailscale n'est pas installé : ouverture de l'App Store.")
                } else {
                    self.append("Impossible d'ouvrir l'App Store.")
                }
            }
        }
    }

    /// Renvoie la position toutes les 30 s : garde la connexion active et
    /// la rouvre si le tunnel a sauté (VPN coupé, verrouillage…).
    private func startRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, self.isActive, !self.isBusy else { continue }
                do {
                    try await self.simulator.update(latitude: self.latitude, longitude: self.longitude)
                } catch {
                    self.append("Connexion perdue, reconnexion…")
                    guard let pairing = PairingStore.load() else { continue }
                    do {
                        try await self.openTunnel(pairing)
                        try await self.simulator.startSimulation(latitude: self.latitude, longitude: self.longitude)
                        self.append("Reconnecté.")
                    } catch {
                        self.append("Échec : \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func save() {
        UserDefaults.standard.set(latitude, forKey: "lat")
        UserDefaults.standard.set(longitude, forKey: "lon")
        UserDefaults.standard.set(deviceIP, forKey: "ip")
    }
}
