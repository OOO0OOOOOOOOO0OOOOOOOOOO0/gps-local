import SwiftUI
import MapKit
import UniformTypeIdentifiers

@main
struct GPSLocalApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    TailscaleShortcutManager.shared.handleURL(url)
                }
        }
    }
}

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var camera: MapCameraPosition = .automatic
    @State private var query = ""
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                MapReader { proxy in
                    Map(position: $camera) {
                        Marker("Position simulée", coordinate: model.coordinate)
                            .tint(model.isActive ? .green : .red)
                    }
                    .onTapGesture { point in
                        if let c = proxy.convert(point, from: .local) {
                            model.latitude = c.latitude
                            model.longitude = c.longitude
                        }
                    }
                }
                .frame(height: 300)

                Form {
                    Section("Recherche") {
                        HStack {
                            TextField("Adresse ou lieu", text: $query)
                                .submitLabel(.search)
                                .onSubmit { Task { await search() } }
                            Button("Chercher") { Task { await search() } }
                        }
                    }

                    Section("Coordonnées (touche la carte pour choisir)") {
                        LabeledContent("Latitude") {
                            TextField("Latitude", value: $model.latitude, format: .number.precision(.fractionLength(6)))
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                        }
                        LabeledContent("Longitude") {
                            TextField("Longitude", value: $model.longitude, format: .number.precision(.fractionLength(6)))
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                        }
                    }

                    Section {
                        Button(model.isActive ? "Déplacer ici" : "Démarrer la simulation") {
                            Task { await model.applyWithTailscale() }
                        }
                        .disabled(model.isBusy || !model.hasPairing)
                        if model.isActive {
                            Button("Arrêter (vraie position)", role: .destructive) {
                                Task { await model.stopWithTailscale() }
                            }
                            .disabled(model.isBusy)
                        }
                    } footer: {
                        Text("LocalDevVPN doit être connecté. Garde GPS Local ouvert ou en arrière-plan : si l'app est fermée, iOS rétablit la vraie position.")
                    }

                    Section("Appareil") {
                        LabeledContent("IP (tunnel)") {
                            TextField("10.7.0.1", text: $model.deviceIP)
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                        }
                        Button(model.hasPairing ? "Remplacer GPSLocal-iPhone.plist" : "Importer GPSLocal-iPhone.plist") {
                            showImporter = true
                        }
                    }

                    Section {
                        Button(model.tailscaleInstalled ? "Ouvrir Tailscale" : "Installer Tailscale") {
                            Task { model.activateTailscale() }
                        }
                    } header: {
                        Text("Tailscale")
                    } footer: {
                        Text("Lance l'app Tailscale pour activer le tunnel depuis cette app. Nécessite l'app Tailscale installée (App Store sinon).")
                    }

                    if !model.log.isEmpty {
                        Section("Journal") {
                            ForEach(Array(model.log.suffix(15).enumerated().reversed()), id: \.offset) { _, line in
                                Text(line).font(.caption.monospaced())
                            }
                        }
                    }
                }
            }
            .navigationTitle("GPS Local")
            .navigationBarTitleDisplayMode(.inline)
            .overlay { if model.isBusy { ProgressView().controlSize(.large) } }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.propertyList, .xml, .data, .item]) { result in
                if case let .success(url) = result { model.importPairing(url) }
            }
            .onAppear { camera = .region(region(for: model.coordinate)) }
        }
    }

    private func region(for c: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: c, latitudinalMeters: 2000, longitudinalMeters: 2000)
    }

    private func search() async {
        guard !query.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else { model.append("Aucun résultat."); return }
            let c = item.placemark.coordinate
            model.latitude = c.latitude
            model.longitude = c.longitude
            camera = .region(region(for: c))
        } catch {
            model.append("Recherche : \(error.localizedDescription)")
        }
    }
}
