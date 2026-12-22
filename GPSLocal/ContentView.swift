import SwiftUI
import MapKit
import AppIntents
import UniformTypeIdentifiers

@main
struct GPSLocalApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                // De retour au premier plan : reconnecte tout de suite si le tunnel a sauté.
                .onChange(of: scenePhase) { _, phase in
                    if phase != .inactive { model.appMoved(toForeground: phase == .active) }
                    if phase == .active { Task { await model.refreshNow() } }
                }
                .sheet(item: $model.whatsNew) { info in WhatsNewView(info: info) }
                .alert("Connexion impossible", isPresented: $model.wifiPrompt) {
                    Button("Réglages Wi‑Fi") { NetworkMonitor.openWiFiSettings() }
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("LocalDevVPN ne marche qu'en Wi‑Fi. Connecte l'iPhone à un réseau Wi‑Fi, puis réessaie.")
                }
        }
    }
}

/// Deux onglets dans la barre du bas (Liquid Glass sur iOS 26 et plus) : Carte et Réglages.
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            MapScreen(movement: model.movement, openSettings: { tab = 1 })
                .modifier(DockBackground())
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
    @ObservedObject var movement: Movement
    let openSettings: () -> Void

    @State private var heading = 0.0
    /// Hauteur du panneau et des onglets, pour centrer la carte dans sa partie visible.
    @State private var panelHeight = 0.0
    @State private var camera: MapCameraPosition = .automatic
    @State private var fullScreen = false
    @State private var query = ""
    @State private var touch: CGPoint?
    @State private var results: [MKMapItem] = []
    @State private var showPlaces = false
    @AppStorage("mapStyle") private var mapStyle = 0
    @FocusState private var searching: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                map
                overlays
            }
            // La carte occupe le haut de l'écran ; en bas, un panneau flouté laisse voir les onglets.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !fullScreen { bottomPanel.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(fullScreen ? .hidden : .visible, for: .tabBar)
            .statusBarHidden(fullScreen)
            .animation(.snappy, value: fullScreen)
            .onAppear { camera = .region(region(for: model.coordinate)) }
            .sheet(isPresented: $showPlaces) {
                PlacesSheet { c in
                    withAnimation { camera = .region(region(for: c)) }
                    choose(c)
                }
                .environmentObject(model)
            }
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let path = movement.runner?.path ?? movement.path {
                    MapPolyline(coordinates: path.points.map(\.coordinate))
                        .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array(movement.stops.dropFirst().enumerated()), id: \.offset) { index, stop in
                    Annotation("Étape \(index + 1)", coordinate: stop.coordinate) {
                        Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(Color.blue, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                    .annotationTitles(.hidden)
                }
                Annotation("Position simulée", coordinate: model.coordinate, anchor: .bottom) {
                    Pin(active: model.isActive)
                }
                .annotationTitles(.hidden)
            }
            .mapStyle(style)
            .safeAreaPadding(.bottom, fullScreen ? 0 : panelHeight)
            .mapControls { MapCompass(); MapScaleView() }
            .onMapCameraChange(frequency: .continuous) { context in
                if movement.joystick { heading = context.camera.heading }
            }
            .onMapCameraChange(frequency: .onEnd) { heading = $0.camera.heading }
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
                        choose(c)
                    }
            )
            // En haut, la carte passe sous l'heure ; en bas, elle s'arrête derrière le panneau flouté.
            .ignoresSafeArea()
        }
    }

    private var overlays: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                if !fullScreen {
                    VStack(spacing: 8) {
                        searchBar
                        if !results.isEmpty { resultsList }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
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
                    if !fullScreen {
                        RoundButton(systemImage: "star", label: "Favoris et récents") {
                            searching = false
                            showPlaces = true
                        }
                        RoundButton(systemImage: "point.topleft.down.to.point.bottomright.curvepath", label: "Trajet") {
                            searching = false
                            if movement.planning { movement.cancelPlan() } else { movement.plan() }
                        }
                        RoundButton(systemImage: "gamecontroller", label: "Joystick") {
                            searching = false
                            if movement.joystick { movement.stop() } else { Task { await movement.showJoystick() } }
                        }
                        // Place gagnée pour les panneaux plus hauts, sur les petits iPhone.
                        if !movement.planning && !movement.isMoving { RoundButton(systemImage: mapStyle == 0 ? "map" : mapStyle == 1 ? "globe.europe.africa.fill" : "square.2.layers.3d", label: "Style de carte") {
                            mapStyle = (mapStyle + 1) % 3
                        } }
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// Panneau du bas, sur un flou qui apparaît en fondu et descend derrière les onglets.
    private var bottomPanel: some View {
        VStack(spacing: 0) {
            if movement.planning {
                PlanPanel(movement: movement)
            } else if let runner = movement.runner {
                TripPanel(movement: movement, runner: runner)
            } else if movement.joystick {
                JoystickPanel(movement: movement, heading: heading)
            } else {
                StatusCard(openSettings: openSettings)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 34)
                        Color.black
                    }
                    .ignoresSafeArea()
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .background {
            GeometryReader { geo in
                Color.clear.onChange(of: geo.size.height + geo.safeAreaInsets.bottom, initial: true) { _, height in panelHeight = height }
            }
        }
        .animation(.snappy, value: movement.planning)
        .animation(.snappy, value: movement.joystick)
    }

    /// Lieu choisi sur la carte, par la recherche ou dans les favoris : étape d'un trajet en
    /// préparation, sinon nouvelle position.
    private func choose(_ c: CLLocationCoordinate2D) {
        if movement.planning {
            searching = false
            Haptics.drop()
            movement.addStop(c)
        } else {
            drop(at: c)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Lieu, adresse ou coordonnées", text: $query)
                .focused($searching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { Task { await search() } }
            if !query.isEmpty {
                Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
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

    private var style: MapStyle {
        switch mapStyle {
        case 1: return .imagery(elevation: .realistic)
        case 2: return .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
        default: return .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
        }
    }

    /// Résultats de recherche : on choisit le bon lieu.
    private var resultsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(results.prefix(6).enumerated()), id: \.offset) { index, item in
                Button {
                    go(to: item.placemark.coordinate)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name ?? "Lieu").font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                        if let address = item.placemark.title, address != item.name {
                            Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if index < min(results.count, 6) - 1 { Divider().padding(.leading, 14) }
            }
        }
        .glass(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func go(to c: CLLocationCoordinate2D) {
        results = []
        withAnimation { camera = .region(region(for: c)) }
        choose(c)
    }

    /// Recherche : coordonnées ou lien collés (direct), sinon une liste de lieux.
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let c = CoordinateParser.parse(text) {
            model.append(String(format: "Coordonnées reconnues : %.6f, %.6f", c.latitude, c.longitude))
            go(to: c)
            return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = region(for: model.coordinate)
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard !response.mapItems.isEmpty else { results = []; model.append("Aucun résultat pour « \(text) »."); return }
            if response.mapItems.count == 1 { go(to: response.mapItems[0].placemark.coordinate) } else { results = response.mapItems }
        } catch {
            results = []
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
    @ObservedObject private var network = NetworkMonitor.shared
    let openSettings: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.hasPairing {
                Button(action: openSettings) {
                    Label("Ajoute le fichier d'appairage dans Réglages pour commencer.", systemImage: "exclamationmark.triangle.fill")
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
                        Button {
                            UIPasteboard.general.string = String(format: "%.6f, %.6f", model.latitude, model.longitude)
                            Haptics.success()
                            copied = true
                        } label: {
                            HStack(spacing: 4) {
                                Text(String(format: "%.5f, %.5f", model.latitude, model.longitude))
                                    .font(.caption.monospacedDigit())
                                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.caption2)
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Copier les coordonnées")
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
                if model.waitingWiFi {
                    Label("Connexion perdue : en attente du Wi‑Fi, la simulation reprendra toute seule.", systemImage: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else if !model.isActive && !model.isBusy && !network.wifi {
                    Label("Wi‑Fi requis pour démarrer (LocalDevVPN ne marche qu'en Wi‑Fi).", systemImage: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if !model.isActive && !model.isBusy {
                    Text("Garde le doigt un instant sur la carte, cherche un lieu, ou colle des coordonnées.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: model.isActive)
        .animation(.snappy, value: model.errorMessage)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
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
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle())
        .accessibilityLabel(label)
    }
}

/// Avant iOS 26, la barre d'onglets devient transparente au-dessus d'une carte : on garde son
/// fond flouté. Sur iOS 26 et plus, elle est déjà en verre.
struct DockBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.toolbarBackground(.regularMaterial, for: .tabBar).toolbarBackground(.visible, for: .tabBar)
        }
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
    @ObservedObject private var network = NetworkMonitor.shared
    @State private var showImporter = false
    @AppStorage("realistic") private var realistic = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !model.hasPairing {
                        Label("Ajoute le fichier d'appairage pour commencer.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    if OnDevicePairing.isSupported {
                        NavigationLink("Créer le fichier sur cet iPhone") {
                            OnDevicePairingView(name: "GPS Local", replacing: model.hasPairing) { try model.savePairing($0) }
                        }
                    }
                    Button(model.hasPairing ? "Remplacer GPSLocal-iPhone.plist" : "Importer GPSLocal-iPhone.plist") {
                        showImporter = true
                    }
                } header: {
                    Text("Appairage")
                } footer: {
                    Text("Le même fichier que Sideload Local. Il se crée sur cet iPhone (iOS 27 ou plus), ou avec gpslocal-pair sur un Mac ou un PC (voir le tuto sur GitHub).")
                }
                Section {
                    HStack {
                        Text("État")
                        Spacer()
                        HStack(spacing: 5) {
                            Image(systemName: network.wifi ? "wifi" : "wifi.exclamationmark")
                            Text(network.summary)
                        }
                        .foregroundStyle(network.wifi ? .green : .orange)
                    }
                    if !network.wifi {
                        Text("Sans Wi‑Fi, la simulation ne peut pas démarrer. Une simulation coupée reprend toute seule quand le Wi‑Fi revient.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { NetworkMonitor.openWiFiSettings() } label: { Label("Ouvrir les réglages Wi‑Fi", systemImage: "wifi") }
                    Button { NetworkMonitor.openAppSettings() } label: { Label("Autorisations (réseau local, position)", systemImage: "lock.shield") }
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
                    Text("LocalDevVPN doit être connecté, et il ne marche qu'en Wi‑Fi (allumer le Wi‑Fi sans réseau ne suffit pas). Garde GPS Local ouvert ou en arrière-plan : si l'app est fermée, iOS rétablit la vraie position.")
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
                    Toggle("Mouvement réaliste", isOn: $realistic)
                } header: {
                    Text("Trajets et joystick")
                } footer: {
                    Text("La vitesse varie un peu, ralentit dans les virages et avant l'arrivée, et la position tremble de quelques mètres, comme un vrai GPS.")
                }
                Section {
                    ShortcutsLink()
                } header: {
                    Text("Siri")
                } footer: {
                    Text("« Va à Maison avec GPS Local » (un de tes favoris) ou « Arrête la simulation avec GPS Local ».")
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
    @State private var confirmClear = false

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
            ShareLink(item: JournalFile.shared.url)
            Button("Effacer", systemImage: "trash", role: .destructive) { confirmClear = true }
        }
        .confirmationDialog("Effacer le journal ?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Effacer", role: .destructive) { model.clearLog() }
        }
    }
}
