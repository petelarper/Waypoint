import MapKit
import SwiftUI

struct ContentView: View {
    enum Mode: Hashable { case teleport, route }

    @EnvironmentObject var sim: Simulator
    @Environment(\.scenePhase) private var scenePhase

    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var picked: CLLocationCoordinate2D?
    @State private var mode = Mode.teleport
    @State private var followRoads = true
    @State private var showSetup = false
    @State private var showPlaces = false
    @State private var placeName = ""
    @State private var search = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            map
            VStack(spacing: 10) {
                header
                toast
                Spacer(minLength: 0)
                if let route = sim.route { progress(route) }
                if !typing { panel }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: sim.route != nil)
            .animation(.easeOut(duration: 0.2), value: typing)
        }
        .tint(.mark)
        .sheet(isPresented: $showSetup) { SetupView() }
        .sheet(isPresented: $showPlaces) {
            PlacesView { place in
                picked = place.coordinate
                camera = .region(.init(center: place.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
            }
        }
        .onAppear {
            sim.refreshSetup()
            if !demo() && !sim.hasPairing { showSetup = true }
        }
        .task {
            if await UpdateCheck.newer() != nil {
                sim.notice = "A newer Waypoint Go is ready. Open Setup and press Renew and update now."
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sim.refreshSetup() }
        }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                if let route = sim.route {
                    MapPolyline(coordinates: route.points).stroke(Color.mark, lineWidth: 4)
                }
                ForEach(sim.places) { place in
                    Annotation(place.name, coordinate: place.coordinate) {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.white)
                            .padding(5).background(Circle().fill(Color.orange))
                    }
                }
                if let target = sim.target {
                    Annotation("", coordinate: target) { dot(filled: true) }
                }
                if let picked {
                    Annotation("", coordinate: picked) { dot(filled: false) }
                }
            }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass() }
            .onTapGesture { location in
                typing = false
                if let point = proxy.convert(location, from: .local) {
                    withAnimation(.easeOut(duration: 0.2)) { picked = point }
                }
            }
        }
        .ignoresSafeArea()
    }

    /// The Mac's map markers: a solid pink dot where the phone is, a ring for the chosen place.
    private func dot(filled: Bool) -> some View {
        Circle()
            .fill(filled ? Color.mark : .white)
            .frame(width: 18, height: 18)
            .overlay(Circle().stroke(filled ? .white : Color.mark, lineWidth: 3))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    }

    // MARK: Header

    private var status: (String, Bool) {
        if sim.active { return sim.connected ? ("Simulating", true) : ("Connecting…", false) }
        if !sim.hasPairing { return ("Not set up", false) }
        if !sim.vpnOn { return ("VPN off", false) }
        return ("Ready", true)
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("Waypoint Go").font(.headline)
                StatusPill(text: status.0, on: status.1)
                    .onTapGesture { showSetup = true }
                Spacer()
                iconButton("star") { showPlaces = true }
                iconButton("gearshape") { showSetup = true }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search a place or lat, lon", text: $search)
                    .focused($typing)
                    .submitLabel(.search)
                    .onSubmit { Task { await find() } }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 12).frame(height: 38)
            .background(Color.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .padding(14)
        .glass()
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.subheadline)
                .frame(width: 32, height: 32)
                .background(Color.fill, in: Circle())
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder private var toast: some View {
        if !sim.error.isEmpty {
            Text(sim.error)
                .font(.footnote).multilineTextAlignment(.center)
                .foregroundStyle(Color.mark)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .glass(14)
                .onTapGesture { showSetup = true }
                .transition(.opacity.combined(with: .move(edge: .top)))
        } else if !sim.notice.isEmpty {
            Text(sim.notice)
                .font(.footnote)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .glass(14)
                .transition(.opacity)
                .task(id: sim.notice) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    withAnimation { sim.notice = "" }
                }
        }
    }

    // MARK: Bottom panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let shown = picked ?? sim.target {
                Readout(latitude: shown.latitude, longitude: shown.longitude)
            } else {
                Text("Tap the map to drop a pin.")
                    .font(.system(size: 22, weight: .light)).foregroundStyle(.secondary)
                    .frame(height: 72, alignment: .center)
            }

            SlidingTabs(options: [(Mode.teleport, "Teleport"), (Mode.route, "Route")], selection: $mode)

            if mode == .teleport { teleportControls } else { routeControls }

            Button { Task { await sim.stop() } } label: { Text("Restore real location") }
                .buttonStyle(SoftButton())
                .disabled(!sim.active)
        }
        .padding(16)
        .glass(24)
        .disabled(sim.busy)
        .overlay { if sim.busy { ProgressView().tint(.mark) } }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var teleportControls: some View {
        VStack(spacing: 8) {
            Button { if let picked { Task { await sim.teleport(to: picked) } } } label: { Text("Set location") }
                .buttonStyle(PrimaryButton())
                .disabled(picked == nil)
            HStack(spacing: 6) {
                TextField("Name this place", text: $placeName)
                    .font(.subheadline)
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Color.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Button("Save") {
                    guard let point = picked ?? sim.target else { return }
                    sim.savePlace(named: placeName, at: point)
                    sim.notice = "Saved \(sim.places.last?.name ?? "place")."
                    placeName = ""
                }
                .buttonStyle(SoftButton()).frame(width: 72)
                .disabled(picked == nil && sim.target == nil)
            }
        }
    }

    private static let presets: [(String, Double)] = [("Walk", 5), ("Run", 10), ("Bike", 18), ("Drive", 60)]
    private static let maxSpeed = 300.0

    private var routeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(sim.speed.rounded()))")
                    .font(.system(size: 28, weight: .ultraLight)).monospacedDigit()
                Text("km/h · \(Int((sim.speed / 1.609).rounded())) mph").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Follow roads", isOn: $followRoads)
                    .toggleStyle(.switch).labelsHidden()
                Text("Roads").font(.caption).foregroundStyle(.secondary)
            }
            // a log scale, as on the Mac: fine control at walking speeds
            Slider(value: Binding(get: { log(max(sim.speed, 1)) / log(Self.maxSpeed) },
                                  set: { sim.speed = max(1, pow(Self.maxSpeed, $0)) }))
            HStack(spacing: 4) {
                ForEach(Self.presets, id: \.0) { name, speed in
                    Button(name) { sim.speed = speed }
                        .buttonStyle(SoftButton(tint: Int(sim.speed) == Int(speed) ? .mark : .primary))
                }
            }
            Button {
                if let picked { Task { await sim.travel(to: picked, followRoads: followRoads) } }
            } label: { Text(sim.active ? "Start route" : "Set a location first") }
                .buttonStyle(PrimaryButton())
                .disabled(picked == nil || !sim.active)
        }
    }

    private func progress(_ route: Route) -> some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.fill2)
                    Capsule().fill(Color.mark)
                        .frame(width: geo.size.width * (route.total > 0 ? route.done / route.total : 1))
                        .animation(.linear(duration: 1), value: route.done)
                }
            }
            .frame(height: 4)
            HStack {
                stat("Travelled", Self.distance(route.done))
                stat("Remaining", Self.distance(route.total - route.done))
                stat("Time left", route.finished ? "Arrived" : Self.duration(route.secondsLeft))
            }
            if !route.finished {
                Button { sim.setPaused(!route.paused) } label: { Text(route.paused ? "Resume route" : "Pause route") }
                    .buttonStyle(SoftButton())
            }
        }
        .padding(16)
        .glass(20)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    static func distance(_ metres: Double) -> String {
        metres >= 1000 ? String(format: "%.1f km", metres / 1000) : "\(Int(metres)) m"
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total >= 3600 ? "\(total / 3600) h \(total % 3600 / 60) min" : "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    // MARK: Search

    private func find() async {
        typing = false
        let text = search.trimmingCharacters(in: .whitespaces)
        // "lat, lon" goes straight to that spot, as on the Mac
        let parts = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 2, let lat = parts[0], let lon = parts[1], abs(lat) <= 90, abs(lon) <= 180 {
            return show(.init(latitude: lat, longitude: lon))
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let item = try? await MKLocalSearch(request: request).start().mapItems.first {
            show(item.placemark.coordinate)
        } else {
            sim.notice = "Nothing found for \(text)."
        }
    }

    private func show(_ point: CLLocationCoordinate2D) {
        picked = point
        withAnimation { camera = .region(.init(center: point, latitudinalMeters: 1500, longitudinalMeters: 1500)) }
    }

    /// `-demo <screen>` opens one screen with sample places, for screenshots in the Simulator.
    private func demo() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return false }
        let paris = CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945)
        if sim.places.isEmpty {
            sim.savePlace(named: "Eiffel Tower", at: paris)
            sim.savePlace(named: "Louvre", at: .init(latitude: 48.8606, longitude: 2.3376))
            sim.savePlace(named: "Golden Gate Bridge", at: .init(latitude: 37.8199, longitude: -122.4783))
        }
        camera = .region(.init(center: paris, latitudinalMeters: 2500, longitudinalMeters: 2500))
        switch args[i + 1] {
        case "setup": showSetup = true
        case "places": showPlaces = true
        case "route": mode = .route; picked = paris
        case "search":
            search = "Louvre Museum"
            Task { await find() }
        default: picked = paris
        }
        return true
    }
}

struct PlacesView: View {
    @EnvironmentObject var sim: Simulator
    @Environment(\.dismiss) private var dismiss
    let choose: (Place) -> Void

    var body: some View {
        NavigationStack {
            List {
                if sim.places.isEmpty {
                    Text("Drop a pin, name it, and save it here.").foregroundStyle(.secondary)
                }
                ForEach(sim.places) { place in
                    Button { choose(place); dismiss() } label: {
                        HStack {
                            Text(place.name).foregroundStyle(.primary)
                            Spacer()
                            Text(String(format: "%.4f, %.4f", place.latitude, place.longitude))
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { sim.places.remove(atOffsets: $0) }
            }
            .navigationTitle("Saved places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.fontWeight(.semibold) }
        }
        .tint(.mark)
        .presentationDetents([.medium, .large])
    }
}
