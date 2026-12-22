import Foundation

private var appSupport: URL {
    let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Ce qu'il faut pour joindre l'iPhone : appairage Remote Pairing + ECID + port.
struct DevicePairing {
    let remotePairing: Data
    let ecid: UInt64
    let port: UInt16
}

/// Fichier « GPSLocal-iPhone.plist », créé sur l'iPhone (iOS 27 ou plus) ou depuis un ordinateur.
enum PairingStore {
    static var url: URL { appSupport.appendingPathComponent("device.plist") }

    static func load() -> DevicePairing? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? parse(data)
    }

    static func save(from source: URL) throws -> DevicePairing {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        return try save(try Data(contentsOf: source))
    }

    /// Copie à partager, sous le nom attendu par Sideload Local et GPS Local.
    static func copyToShare() -> URL? {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("GPSLocal-iPhone.plist")
        guard let data = try? Data(contentsOf: url),
              (try? data.write(to: copy, options: [.atomic, .completeFileProtection])) != nil else { return nil }
        return copy
    }

    static func save(_ data: Data) throws -> DevicePairing {
        let pairing = try parse(data)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try? FileManager.default.removeItem(at: appSupport.appendingPathComponent("pairing.plist")) // ancien format
        return pairing
    }

    private static func parse(_ data: Data) throws -> DevicePairing {
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = plist as? [String: Any] else { throw invalid("Ce fichier n'est pas un plist.") }
        if dict["HostCertificate"] != nil {
            throw invalid("C'est l'ancien fichier d'appairage (iPhone.plist). Importe GPSLocal-iPhone.plist.")
        }
        guard dict["Format"] as? String == "GPSLocal/1",
              let rp = dict["RemotePairing"] as? Data,
              let ecid = (dict["ECID"] as? NSNumber)?.uint64Value,
              let port = (dict["RemotePairingPort"] as? NSNumber)?.uint16Value
        else { throw invalid("Ce fichier n'est pas un fichier GPS Local valide.") }
        return DevicePairing(remotePairing: rp, ecid: ecid, port: port)
    }

    private static func invalid(_ text: String) -> Error {
        CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

/// Image disque développeur personnalisée (identique pour tous les iPhone iOS 17+),
/// téléchargée une seule fois depuis le dépôt public doronz88/DeveloperDiskImage.
enum DeveloperImageStore {
    private static let base = URL(string: "https://github.com/doronz88/DeveloperDiskImage/raw/main/PersonalizedImages/Xcode_iOS_DDI_Personalized/")!
    private static let names = ["Image.dmg", "Image.dmg.trustcache", "BuildManifest.plist"]
    private static var directory: URL { appSupport.appendingPathComponent("DDI", isDirectory: true) }

    static func load(log: @escaping @MainActor (String) -> Void) async throws -> DeveloperImageFiles {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in names {
            let destination = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) { continue }
            await log("Téléchargement de \(name)…")
            let (temp, response) = try await URLSession.shared.download(from: base.appendingPathComponent(name))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: temp, to: destination)
        }
        return DeveloperImageFiles(
            image: try Data(contentsOf: directory.appendingPathComponent("Image.dmg")),
            trustCache: try Data(contentsOf: directory.appendingPathComponent("Image.dmg.trustcache")),
            buildManifest: try Data(contentsOf: directory.appendingPathComponent("BuildManifest.plist")))
    }
}
