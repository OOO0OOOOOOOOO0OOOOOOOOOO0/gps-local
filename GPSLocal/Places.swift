import Foundation
import CoreLocation
import SwiftUI

/// Un lieu gardé : favori nommé, ou position récente.
struct Place: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var date = Date()

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var coordinatesText: String { String(format: "%.5f, %.5f", latitude, longitude) }

    /// Distance en mètres avec une autre position.
    func distance(to c: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
    }
}

/// Favoris et récents, gardés dans les réglages de l'app.
enum PlaceStore {
    static func load(_ key: String) -> [Place] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Place].self, from: data)) ?? []
    }

    static func save(_ places: [Place], _ key: String) {
        if let data = try? JSONEncoder().encode(places) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Lit des coordonnées collées : « 48.8584, 2.2945 », « 48.8584 2.2945 », ou un lien
/// Google Maps (…/@48.85,2.29,…, ?q=48.85,2.29) ou Plans d'Apple (?ll=48.85,2.29).
enum CoordinateParser {
    static func parse(_ text: String) -> CLLocationCoordinate2D? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // Liens : on cherche « @lat,lon » ou la valeur de ll / q / query / daddr / sll.
        if t.contains("://") || t.hasPrefix("maps.") {
            if let r = t.range(of: #"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#, options: .regularExpression) {
                return pair(String(t[r].dropFirst()))
            }
            if let components = URLComponents(string: t) {
                for item in components.queryItems ?? [] where ["ll", "q", "query", "daddr", "sll", "center", "coordinate"].contains(item.name) {
                    if let value = item.value, let c = pair(value) { return c }
                }
            }
            return nil
        }
        return pair(t)
    }

    /// Exactement deux nombres (séparés par une virgule, un point-virgule ou des espaces).
    private static func pair(_ text: String) -> CLLocationCoordinate2D? {
        let cleaned = text.replacingOccurrences(of: "°", with: " ")
        let numbers = cleaned
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard numbers.count == 2, let lat = Double(numbers[0]), let lon = Double(numbers[1]) else { return nil }
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        guard CLLocationCoordinate2DIsValid(c), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return c
    }
}

/// Nom lisible d'une position (« Rue de Rivoli, Paris »), sinon ses coordonnées.
enum PlaceNamer {
    static func name(for c: CLLocationCoordinate2D) async -> String {
        let fallback = String(format: "%.5f, %.5f", c.latitude, c.longitude)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)).first else {
            return fallback
        }
        let parts = [placemark.thoroughfare ?? placemark.name, placemark.locality ?? placemark.administrativeArea]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        return unique.isEmpty ? fallback : unique.joined(separator: ", ")
    }
}

// MARK: - Notes de version

struct ReleaseNote: Identifiable {
    var id: String { version }
    let version: String
    let new: [String]
    let fixes: [String]
}

/// Notes courtes, affichées au premier lancement après une mise à jour.
/// À compléter à chaque version : nouveautés, et corrections seulement s'il y en a.
enum ReleaseNotes {
    static let all: [ReleaseNote] = [
        ReleaseNote(version: "2.0.0",
                    new: ["Carte plus agréable : elle garde le haut de l'écran, et un panneau flouté en bas laisse voir les onglets.",
                          "Trajets sur de vraies routes, à pied, à vélo ou en voiture, avec plusieurs étapes, pause, boucle et aller-retour.",
                          "Joystick pour te déplacer à la main.",
                          "Import et export de trajets GPX.",
                          "Mouvement réaliste : vitesse variable et léger tremblement (Réglages).",
                          "Siri et Raccourcis : « Va à Maison avec GPS Local »."],
                    fixes: []),
        ReleaseNote(version: "1.3.8",
                    new: ["Créer le fichier d'appairage directement sur l'iPhone, sans ordinateur (iOS 27 ou plus) : Réglages › Créer le fichier sur cet iPhone."],
                    fixes: []),
        ReleaseNote(version: "1.3.7",
                    new: ["Détection du Wi‑Fi : sans Wi‑Fi, fenêtre « Connexion impossible » avec un bouton Réglages Wi‑Fi.",
                          "Simulation coupée sans Wi‑Fi : elle reprend toute seule dès que le Wi‑Fi revient.",
                          "Réglages › Connexion : état du réseau et accès aux réglages Wi‑Fi."],
                    fixes: ["Plus d'essais inutiles toutes les 30 s quand l'iPhone n'est pas en Wi‑Fi."]),
        ReleaseNote(version: "1.3.5",
                    new: ["Le journal est gardé après la fermeture de l'app, avec la cause des coupures. Tu peux le partager ou l'effacer dans Réglages › Journal."],
                    fixes: ["Si la connexion saute pendant que l'iPhone est verrouillé, GPS Local peut se reconnecter sans attendre le déverrouillage."]),
        ReleaseNote(version: "1.3.4",
                    new: [],
                    fixes: ["« Réimporte le fichier .plist » à tort depuis la 1.3.1 : la recherche de ports, qui dérangeait LocalDevVPN, est retirée."]),
        ReleaseNote(version: "1.3.3",
                    new: [],
                    fixes: ["La simulation remarche en données mobiles (la 1.3.2 la bloquait à tort sans Wi‑Fi)."]),
        ReleaseNote(version: "1.3.1",
                    new: [],
                    fixes: ["Connexion sans Wi‑Fi : si le port de l'iPhone a changé, il est retrouvé à travers le tunnel."]),
        ReleaseNote(version: "1.3.0",
                    new: ["Favoris : garde un lieu et reviens-y d'un geste.",
                          "Récents : les dernières positions utilisées.",
                          "Recherche : liste de résultats, coordonnées et liens Google Maps / Plans acceptés.",
                          "Style de carte : standard, satellite ou mixte.",
                          "Copier les coordonnées."],
                    fixes: []),
    ]

    /// Versions plus récentes que `old`, jusqu'à `new` comprise.
    static func between(_ old: String, and new: String) -> [ReleaseNote] {
        all.filter { isNewer($0.version, than: old) && !isNewer($0.version, than: new) }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let parse = { (v: String) in v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parse(a), y = parse(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

struct WhatsNew: Identifiable {
    var id: String { to }
    let from: String
    let to: String
    let notes: [ReleaseNote]
}

struct WhatsNewView: View {
    let info: WhatsNew
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GPS Local \(info.to)").font(.headline)
                        Text("Mis à jour depuis la \(info.from)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(info.notes) { note in
                    if !note.new.isEmpty {
                        Section(info.notes.count > 1 ? "Nouveautés \(note.version)" : "Nouveautés") {
                            ForEach(note.new, id: \.self) { Label($0, systemImage: "sparkles") }
                        }
                    }
                    if !note.fixes.isEmpty {
                        Section(info.notes.count > 1 ? "Corrections \(note.version)" : "Corrections") {
                            ForEach(note.fixes, id: \.self) { Label($0, systemImage: "wrench.and.screwdriver") }
                        }
                    }
                }
            }
            .navigationTitle("Mise à jour installée")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Continuer") { dismiss() }.fontWeight(.semibold) }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Favoris et récents

struct PlacesSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Appelé quand on choisit un lieu (la carte s'y déplace).
    let go: (CLLocationCoordinate2D) -> Void
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Task {
                            name = await PlaceNamer.name(for: model.coordinate)
                            naming = true
                        }
                    } label: {
                        Label("Ajouter la position du pin", systemImage: "star.fill")
                    }
                    .disabled(model.favorites.contains { $0.distance(to: model.coordinate) < 15 })
                } footer: {
                    Text(String(format: "Pin : %.5f, %.5f", model.latitude, model.longitude))
                }
                if !model.favorites.isEmpty {
                    Section("Favoris") {
                        ForEach(model.favorites) { place in
                            row(place, icon: "star.fill", tint: .yellow)
                        }
                        .onDelete { model.removeFavorites(at: $0) }
                        .onMove { model.moveFavorites(from: $0, to: $1) }
                    }
                }
                if !model.history.isEmpty {
                    Section {
                        ForEach(model.history) { place in
                            row(place, icon: "clock.arrow.circlepath", tint: .secondary)
                                .swipeActions(edge: .leading) {
                                    Button { model.addFavorite(name: place.name, at: place.coordinate) } label: { Label("Favori", systemImage: "star") }
                                        .tint(.yellow)
                                }
                        }
                    } header: {
                        HStack {
                            Text("Récents")
                            Spacer()
                            Button("Effacer") { model.clearHistory() }.font(.caption).textCase(nil)
                        }
                    }
                }
                if model.favorites.isEmpty && model.history.isEmpty {
                    Text("Aucun lieu pour l'instant. Les positions que tu utilises apparaîtront ici.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Lieux")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if !model.favorites.isEmpty { EditButton() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
            }
            .alert("Nouveau favori", isPresented: $naming) {
                TextField("Nom", text: $name)
                Button("Ajouter") { model.addFavorite(name: name, at: model.coordinate) }
                Button("Annuler", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ place: Place, icon: String, tint: Color) -> some View {
        Button {
            go(place.coordinate)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).foregroundStyle(.primary).lineLimit(1)
                    Text(place.coordinatesText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                if place.distance(to: model.coordinate) < 15 {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(model.isActive ? .green : .red)
                }
            }
        }
    }
}
