import SwiftUI
import MapKit
import UniformTypeIdentifiers

@main
struct GPSLocalApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                // De retour au premier plan : reconnecte tout de suite si le tunnel a sauté.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await model.refreshNow() } }
                }
        }
    }
}

/// Deux onglets dans la barre du bas (Liquid Glass sur iOS 26 et plus) : Carte et Réglages.
struct ContentView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            MapScreen(openSettings: { tab = 1 })
                .tabItem { Label("Carte", systemImage: "map.fill") }
                .tag(0)
            SettingsScreen()
                .tabItem { Label("Réglages", systemImage: "gearshape.fill") }
                .tag(1)
        }
    }
}

// MARK: - Carte

struct MapScreen: View {
    @EnvironmentObject private var model: AppModel
    let openSettings: () -> Void

    @State private var camera: MapCameraPosition = .automatic
    @State private var fullScreen = false
    @State private var query = ""
    @State private var touch: CGPoint?
    @FocusState private var searching: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                map
                overlays
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(fullScreen ? .hidden : .visible, for: .tabBar)
            .statusBarHidden(fullScreen)
            .animation(.snappy, value: fullScreen)
            .onAppear { camera = .region(region(for: model.coordinate)) }
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                Annotation("Position simulée", coordinate: model.coordinate, anchor: .bottom) {
                    Pin(active: model.isActive)
                }
                .annotationTitles(.hidden)
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass(); MapScaleView() }
            // Où le doigt s'est posé (connu dès le contact).
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        if touch == nil { touch = value.startLocation; Haptics.prepare() }
                    }
                    .onEnded { _ in touch = nil }
            )
            // Appui court (0,25 s) sans bouger : pose le pin tout de suite, doigt encore posé.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.25, maximumDistance: 12)
                    .onEnded { _ in
                        guard let point = touch, let c = proxy.convert(point, from: .local) else { return }
                        drop(at: c)
                    }
            )
            .ignoresSafeArea()
        }
    }

    private var overlays: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if !fullScreen { searchBar.transition(.move(edge: .top).combined(with: .opacity)) }
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    RoundButton(systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                label: fullScreen ? "Quitter le plein écran" : "Plein écran") {
                        searching = false
                        fullScreen.toggle()
                    }
                    RoundButton(systemImage: "location.viewfinder", label: "Recentrer sur le pin") {
                        withAnimation { camera = .region(region(for: model.coordinate)) }
                    }
                }
            }
            Spacer()
            if !fullScreen {
                StatusCard(openSettings: openSettings)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Rechercher un lieu", text: $query)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { Task { await search() } }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Effacer")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .glass(Capsule())
    }

    private func drop(at c: CLLocationCoordinate2D) {
        searching = false
        Haptics.drop()
        Task {
            await model.moveTo(c)
            if model.errorMessage == nil { Haptics.success() } else { Haptics.error() }
        }
    }

    private func region(for c: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: c, latitudinalMeters: 2000, longitudinalMeters: 2000)
    }

    /// Recherche : va au lieu trouvé, y pose le pin et y met la position.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else { model.append("Aucun résultat pour « \(text) »."); return }
            let c = item.placemark.coordinate
            withAnimation { camera = .region(region(for: c)) }
            drop(at: c)
        } catch {
            model.append("Recherche : \(error.localizedDescription)")
        }
    }
}

/// Le pin : vert quand la position est simulée, rouge sinon.
struct Pin: View {
    let active: Bool

    var body: some View {
        Image(systemName: "mappin.circle.fill")
            .font(.system(size: 34))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, active ? Color.green : Color.red)
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .padding(.bottom, -4)
    }
}

/// Carte de statut en bas de la carte : état, coordonnées, arrêter.
struct StatusCard: View {
    @EnvironmentObject private var model: AppModel
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.hasPairing {
                Button(action: openSettings) {
                    Label("Importe GPSLocal-iPhone.plist dans Réglages pour commencer.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.leading)
                }
            } else {
                HStack(spacing: 10) {
                    if model.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Circle().fill(model.isActive ? Color.green : Color.secondary.opacity(0.5)).frame(width: 10, height: 10)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(String(format: "%.5f, %.5f", model.latitude, model.longitude))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    if model.isActive {
                        Button("Arrêter", role: .destructive) { Task { await model.stop() } }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .disabled(model.isBusy)
                    } else if !model.isBusy {
                        Button("Démarrer") { Task { await model.apply() } }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .tint(.green)
                    }
                }
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else if !model.isActive && !model.isBusy {
                    Text("Garde le doigt un instant sur la carte pour placer le pin et y mettre ta position.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .animation(.snappy, value: model.isActive)
        .animation(.snappy, value: model.errorMessage)
    }

    private var title: String {
        if model.isBusy { return model.isActive ? "Déplacement…" : "Connexion…" }
        return model.isActive ? "Position simulée" : "Vraie position"
    }
}

struct RoundButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle())
        .accessibilityLabel(label)
    }
}

/// Retours haptiques : un « toc » quand le pin se pose, puis réussite ou erreur.
@MainActor
enum Haptics {
    private static let impact = UIImpactFeedbackGenerator(style: .heavy)
    private static let notify = UINotificationFeedbackGenerator()

    static func prepare() { impact.prepare(); notify.prepare() }
    static func drop() { impact.impactOccurred(intensity: 1) }
    static func success() { notify.notificationOccurred(.success) }
    static func error() { notify.notificationOccurred(.error) }
}

extension View {
    /// Liquid Glass sur iOS 26 et plus, verre dépoli avant.
    @ViewBuilder func glass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
    }
}

// MARK: - Réglages

struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !model.hasPairing {
                        Label("Importe GPSLocal-iPhone.plist pour commencer.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    Button(model.hasPairing ? "Remplacer GPSLocal-iPhone.plist" : "Importer GPSLocal-iPhone.plist") {
                        showImporter = true
                    }
                } header: {
                    Text("Appairage")
                } footer: {
                    Text("Créé une fois avec gpslocal-pair sur un Mac ou un PC (voir le tuto sur GitHub).")
                }
                Section {
                    LabeledContent("IP (tunnel)") {
                        TextField("10.7.0.1", text: $model.deviceIP)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                            .onSubmit { model.save() }
                    }
                } header: {
                    Text("Connexion")
                } footer: {
                    Text("LocalDevVPN doit être connecté. Garde GPS Local ouvert ou en arrière-plan : si l'app est fermée, iOS rétablit la vraie position.")
                }
                Section {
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
                    Button(model.isActive ? "Déplacer ici" : "Démarrer ici") { Task { await model.apply() } }
                        .disabled(model.isBusy)
                    if model.isActive {
                        Button("Arrêter (vraie position)", role: .destructive) { Task { await model.stop() } }
                            .disabled(model.isBusy)
                    }
                } header: {
                    Text("Coordonnées précises")
                }
                Section {
                    NavigationLink("Journal") { LogScreen() }
                } header: {
                    Text("Diagnostic")
                }
                Section {
                    LabeledContent("Développé par", value: AppModel.author)
                    if let url = URL(string: "https://github.com/\(AppModel.repository)") {
                        Link(destination: url) {
                            Label("Code source sur GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                } header: {
                    Text("Crédits")
                } footer: {
                    Text("GPS Local \(AppModel.version) · libre et gratuit (licence MIT).")
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
            }
            .navigationTitle("Réglages")
            .onDisappear { model.save() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.propertyList, .xml, .data, .item]) { result in
                if case let .success(url) = result { model.importPairing(url) }
            }
        }
    }
}

struct LogScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.log.isEmpty {
                Text("Rien pour l'instant.").foregroundStyle(.secondary)
            }
            ForEach(Array(model.log.enumerated().reversed()), id: \.offset) { _, line in
                Text(line)
                    .font(.caption.monospaced())
                    .foregroundStyle(line.contains("Erreur") || line.hasPrefix("→") || line.contains("  →") ? .red : .primary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: model.log.joined(separator: "\n"))
        }
    }
}
