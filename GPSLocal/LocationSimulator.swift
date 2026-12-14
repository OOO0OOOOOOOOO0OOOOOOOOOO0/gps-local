import Foundation
import Darwin

/// Erreurs remontées par la couche idevice.
enum SimError: LocalizedError {
    case ffi(step: String, code: Int32, message: String)
    case badAddress(String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case let .ffi(step, code, message): return "\(step) : [\(code)] \(message)"
        case let .badAddress(ip): return "Adresse IP invalide : \(ip)"
        case .notConnected: return "Le tunnel n'est pas ouvert."
        }
    }
}

/// Convertit une erreur C de idevice en erreur Swift (et la libère).
private func check(_ err: UnsafeMutablePointer<IdeviceFfiError>?, _ step: String) throws {
    guard let err else { return }
    let message = err.pointee.message.map { String(cString: $0) } ?? "erreur inconnue"
    let code = err.pointee.code
    idevice_error_free(err)
    throw SimError.ffi(step: step, code: code, message: message)
}

/// Les trois fichiers de l'image disque développeur personnalisée (iOS 17+).
struct DeveloperImageFiles {
    let image: Data
    let trustCache: Data
    let buildManifest: Data
}

/// Parle aux services développeur de l'iPhone lui-même, à travers le tunnel
/// local (LocalDevVPN) : Remote Pairing (le chemin sans fil d'Xcode) -> tunnel
/// TLS-PSK -> RSD -> DVT -> com.apple.instruments.server.services.LocationSimulation.
///
/// Depuis iOS 27, lockdownd refuse d'ouvrir ses services quand la connexion
/// arrive par le réseau : on passe donc par remotepairingd, comme Xcode en Wi-Fi.
///
/// Toutes les fonctions C sont bloquantes : elles tournent sur une file série.
final class LocationSimulator: @unchecked Sendable {
    /// Nom d'hôte enregistré lors de l'appairage : il doit être identique ici.
    static let hostName = "GPSLocal"

    private let queue = DispatchQueue(label: "local.gpslocal.idevice")

    // Handles vivants pendant la simulation (la position simulée est
    // annulée par iOS dès que la connexion DVT se ferme).
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var server: OpaquePointer?
    private var simulation: OpaquePointer?

    // MARK: - API publique

    /// Ouvre le tunnel Remote Pairing vers `ip:port`. Ferme d'abord l'ancien.
    func connect(ip: String, port: UInt16, remotePairing: Data) async throws {
        try await run {
            self.teardown()

            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { throw SimError.badAddress(ip) }

            var pairing: OpaquePointer?
            try remotePairing.withUnsafeBytes { raw in
                try check(rp_pairing_file_from_bytes(raw.bindMemory(to: UInt8.self).baseAddress, UInt(raw.count), &pairing),
                          "Lecture du fichier d'appairage")
            }
            defer { rp_pairing_file_free(pairing) } // emprunté, jamais consommé

            var adapter: OpaquePointer?
            var handshake: OpaquePointer?
            let err = withUnsafePointer(to: address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    tunnel_create_rppairing(sa, socklen_t(MemoryLayout<sockaddr_in>.size), Self.hostName,
                                            pairing, nil, nil, &adapter, &handshake)
                }
            }
            try check(err, "Tunnel Remote Pairing (port \(port))")
            self.adapter = adapter
            self.handshake = handshake
        }
    }

    /// Indique si l'image développeur est montée (tunnel ouvert requis).
    func isDeveloperImageMounted() async throws -> Bool {
        try await run {
            guard let adapter = self.adapter, let handshake = self.handshake else { throw SimError.notConnected }
            var mounter: OpaquePointer?
            try check(image_mounter_connect_rsd(adapter, handshake, &mounter), "Connexion au service d'images")
            defer { image_mounter_free(mounter) }

            var signature: UnsafeMutablePointer<UInt8>?
            var length = 0
            if let err = image_mounter_lookup_image(mounter, "Personalized", &signature, &length) {
                idevice_error_free(err)
                return false
            }
            if let signature { idevice_data_free(signature, UInt(length)) }
            return length > 0
        }
    }

    /// Monte l'image développeur personnalisée (à refaire après chaque redémarrage).
    /// Le tunnel doit être rouvert ensuite pour voir les nouveaux services.
    func mountDeveloperImage(files: DeveloperImageFiles, ecid: UInt64) async throws {
        try await run {
            guard let adapter = self.adapter, let handshake = self.handshake else { throw SimError.notConnected }
            var mounter: OpaquePointer?
            try check(image_mounter_connect_rsd(adapter, handshake, &mounter), "Connexion au service d'images")
            defer { image_mounter_free(mounter) }

            try files.image.withUnsafeBytes { img in
                try files.trustCache.withUnsafeBytes { tc in
                    try files.buildManifest.withUnsafeBytes { bm in
                        try check(
                            image_mounter_mount_personalized_rsd(
                                mounter, adapter, handshake,
                                img.bindMemory(to: UInt8.self).baseAddress, img.count,
                                tc.bindMemory(to: UInt8.self).baseAddress, tc.count,
                                bm.bindMemory(to: UInt8.self).baseAddress, bm.count,
                                nil, ecid),
                            "Montage de l'image développeur")
                    }
                }
            }
        }
    }

    /// Ouvre le canal DVT dans le tunnel et fixe la position simulée.
    func startSimulation(latitude: Double, longitude: Double) async throws {
        try await run {
            guard let adapter = self.adapter, let handshake = self.handshake else { throw SimError.notConnected }
            do {
                var server: OpaquePointer?
                try check(remote_server_connect_rsd(adapter, handshake, &server), "Connexion DVT")
                self.server = server

                var simulation: OpaquePointer?
                try check(location_simulation_new(server, &simulation), "Service LocationSimulation")
                self.simulation = simulation

                try check(location_simulation_set(simulation, latitude, longitude), "Envoi de la position")
            } catch {
                self.teardown()
                throw error
            }
        }
    }

    /// Change la position sans rouvrir la connexion.
    func update(latitude: Double, longitude: Double) async throws {
        try await run {
            guard let simulation = self.simulation else { throw SimError.notConnected }
            try check(location_simulation_set(simulation, latitude, longitude), "Envoi de la position")
        }
    }

    /// Rend la vraie position à l'iPhone et ferme le tunnel.
    func stop() async {
        _ = try? await run {
            if let simulation = self.simulation, let err = location_simulation_clear(simulation) {
                idevice_error_free(err)
            }
            self.teardown()
        }
    }

    /// Ferme le tunnel sans toucher à la position.
    func disconnect() async {
        _ = try? await run { self.teardown() }
    }

    // MARK: - Interne

    private func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// À appeler uniquement depuis `queue`. Libère dans l'ordre inverse de création.
    private func teardown() {
        if let simulation { location_simulation_free(simulation) }
        if let server { remote_server_free(server) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        simulation = nil
        server = nil
        handshake = nil
        adapter = nil
    }
}
