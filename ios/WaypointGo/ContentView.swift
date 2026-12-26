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
    @State private var naming = false
    @State private var placeName = ""
    @State private var search = ""
    @State private var tuning = false      // the fine speed slider is open
    @State private var ending = false      // the "end the route" choice is showing
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            map
            VStack(spacing: Space.s) {
                header
                toast
                Spacer(minLength: 0)
                if !typing {
                    if let route = sim.route { routeBar(route) } else { panel }
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.xs)
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: sim.route != nil)
            .animation(.easeOut(duration: 0.2), value: typing)
            .animation(.easeOut(duration: 0.2), value: mode)
        }
        .tint(.control)
        .sheet(isPresented: $showSetup) { SetupView() }
        .sheet(isPresented: $showPlaces) {
            PlacesView { place in
                picked = place.coordinate
                camera = .region(.init(center: place.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
            }
        }
        .alert("Save this place", isPresented: $naming) {
            TextField("Name", text: $placeName)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) { placeName = "" }
        }
        .confirmationDialog("End the route", isPresented: $ending) {
            Button("Stay where the route got to") { sim.holdHere() }
            Button("Restore real location", role: .destructive) { Task { await sim.stop() } }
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
                    MapPolyline(coordinates: route.points)
                        .stroke(Color.asphalt, style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: route.points)
                        .stroke(Color.mark, style: StrokeStyle(lineWidth: 4, lineCap: .butt, lineJoin: .round, dash: [14, 10]))
                }
                ForEach(sim.places) { place in
                    Annotation(place.name, coordinate: place.coordinate) {
                        Image(systemName: "star.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.mark)
                            .frame(width: 18, height: 18).background(Circle().fill(Color.asphalt))
                            .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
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
                if sim.route != nil { return }   // a running route keeps its destination
                if let point = proxy.convert(location, from: .local) {
                    withAnimation(.easeOut(duration: 0.2)) { picked = point }
                }
            }
        }
        .ignoresSafeArea()
    }

    /// The Mac's map markers: a solid yellow dot where the phone is, a ring for the chosen place.
    private func dot(filled: Bool) -> some View {
        Circle()
            .fill(filled ? Color.mark : .asphalt)
            .frame(width: 14, height: 14)
            .padding(4).background(Circle().fill(filled ? Color.asphalt : .mark))
            .padding(2).background(Circle().fill(Color.asphalt))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    }

    // MARK: Header

    private enum Health { case good, idle, problem }

    private var status: (text: String, health: Health) {
        if sim.active { return sim.connected ? ("Simulating", .good) : ("Connecting…", .idle) }
        if !sim.hasPairing { return ("Not set up", .problem) }
        if !sim.vpnOn { return ("VPN off", .problem) }
        return ("Ready", .idle)
    }

    private func color(_ health: Health) -> Color {
        switch health {
        case .good: return .okGreen
        case .idle: return .secondary.opacity(0.5)
        case .problem: return .bad
        }
    }

    /// One bar: search, a status dot, and a menu for places and setup.
    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(.secondary)
                TextField("Search a place or lat, lon", text: $search)
                    .font(.subheadline)
                    .focused($typing)
                    .submitLabel(.search)
                    .onSubmit { Task { await find() } }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Circle().fill(color(status.health)).frame(width: 7, height: 7)
                    .accessibilityLabel(status.text)
                Menu {
                    Button { showPlaces = true } label: { Label("Saved places", systemImage: "star") }
                    Button { showSetup = true } label: { Label("Setup", systemImage: "gearshape") }
                    Divider()
                    Text("\(status.text) · Waypoint Go \(AppInfo.version)")
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
            }
            .padding(.leading, Space.m).padding(.trailing, Space.xs)
            .frame(height: 44)
            .panel(22)

            // only when something needs fixing, so a working app shows nothing here
            if status.health == .problem && !sim.active {
                Button { showSetup = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.bad)
                        Text(status.text).foregroundStyle(.primary.opacity(0.8))
                        Text("Set up").foregroundStyle(Color.control).fontWeight(.semibold)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.panel, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .padding(.leading, Space.xs)
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if !sim.error.isEmpty {
            message(sim.error, Color.bad, "exclamationmark.circle.fill")
                .onTapGesture { showSetup = true }
        } else if !sim.notice.isEmpty {
            message(sim.notice, .secondary, "info.circle.fill")
                .task(id: sim.notice) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    withAnimation { sim.notice = "" }
                }
        }
    }

    private func message(_ text: String, _ tint: Color, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(.primary).lineLimit(3)
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .padding(.horizontal, Space.m).padding(.vertical, 10)
        .panel(16)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Bottom panel

    private var panel: some View {
        VStack(spacing: Space.m) {
            HStack(spacing: Space.s) {
                if let shown = picked ?? sim.target {
                    if sim.active && picked == nil {
                        Circle().fill(Color.okGreen).frame(width: 7, height: 7)
                    }
                    Coordinates(point: shown)
                } else {
                    Text("Tap the map to drop a pin")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.s)
                ModeSwitch(options: [(Mode.teleport, "mappin", "Teleport"),
                                     (Mode.route, "point.topleft.down.to.point.bottomright.curvepath", "Route")],
                           selection: $mode)
            }

            if mode == .route { routeOptions }

            HStack(spacing: Space.s) {
                if mode == .teleport {
                    Button { naming = true } label: { Image(systemName: "star") }
                        .buttonStyle(IconButton())
                        .disabled(picked == nil && sim.target == nil)
                        .accessibilityLabel("Save this place")
                    Button { if let picked { Task { await sim.teleport(to: picked) } } } label: { Text("Set location") }
                        .buttonStyle(PrimaryButton())
                        .disabled(picked == nil)
                } else {
                    Button {
                        if let picked { Task { await sim.travel(to: picked, followRoads: followRoads) } }
                    } label: { Text(sim.active ? "Start route" : "Set a location first") }
                        .buttonStyle(PrimaryButton())
                        .disabled(picked == nil || !sim.active)
                }
                if sim.active {
                    Button { Task { await sim.stop() } } label: { Image(systemName: "location.slash") }
                        .buttonStyle(IconButton())
                        .accessibilityLabel("Restore real location")
                }
            }
        }
        .padding(Space.m)
        .panel(22)
        .disabled(sim.busy)
        .overlay { if sim.busy { ProgressView().tint(.control) } }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private static let presets: [(name: String, symbol: String, speed: Double)] = [
        ("Walk", "figure.walk", 5), ("Run", "figure.run", 10), ("Bike", "bicycle", 18), ("Drive", "car.fill", 60),
    ]
    private static let maxSpeed = 300.0

    private var preset: (name: String, symbol: String, speed: Double)? {
        Self.presets.first { Int($0.speed) == Int(sim.speed.rounded()) }
    }

    /// Speed and road choice in one row of chips; the fine slider opens from the speed chip.
    private var routeOptions: some View {
        VStack(spacing: Space.s) {
            HStack(spacing: 6) {
                ForEach(Self.presets, id: \.name) { item in
                    Button { sim.speed = item.speed } label: { Image(systemName: item.symbol) }
                        .buttonStyle(Chip(on: preset?.name == item.name))
                        .accessibilityLabel(item.name)
                }
                Button { tuning.toggle() } label: {
                    Text("\(Int(sim.speed.rounded())) km/h").frame(maxWidth: .infinity)
                }
                .buttonStyle(Chip(on: tuning))
                Button { followRoads.toggle() } label: { Image(systemName: "road.lanes") }
                    .buttonStyle(Chip(on: followRoads))
                    .accessibilityLabel(followRoads ? "Following roads" : "Straight line")
            }
            if tuning {
                // a log scale, as on the Mac: fine control at walking speeds
                Slider(value: Binding(get: { log(max(sim.speed, 1)) / log(Self.maxSpeed) },
                                      set: { sim.speed = max(1, pow(Self.maxSpeed, $0)) }))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: tuning)
    }

    // MARK: Running route

    /// While a route runs, the panel shrinks to this one bar: what is left, and pause, speed and stop.
    private func routeBar(_ route: Route) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: Space.s) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(route.finished ? "Arrived" : Self.distance(route.total - route.done))
                        .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    Text(route.finished ? "\(Self.distance(route.total)) travelled"
                         : route.paused ? "Paused · \(Self.duration(route.secondsLeft)) left"
                         : "\(Self.duration(route.secondsLeft)) left · \(Int(sim.speed.rounded())) km/h")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !route.finished {
                    Menu {
                        ForEach(Self.presets, id: \.name) { item in
                            Button { sim.speed = item.speed } label: {
                                Label("\(item.name) · \(Int(item.speed)) km/h", systemImage: item.symbol)
                            }
                        }
                    } label: {
                        Image(systemName: preset?.symbol ?? "speedometer")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.fill))
                    }
                    .accessibilityLabel("Speed")
                    Button { sim.setPaused(!route.paused) } label: {
                        Image(systemName: route.paused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(RoundButton(filled: true))
                    .accessibilityLabel(route.paused ? "Resume" : "Pause")
                    Button { ending = true } label: { Image(systemName: "xmark") }
                        .buttonStyle(RoundButton())
                        .accessibilityLabel("End route")
                } else {
                    Button { sim.holdHere() } label: { Image(systemName: "checkmark") }
                        .buttonStyle(RoundButton(filled: true))
                        .accessibilityLabel("Done")
                    Button { Task { await sim.stop() } } label: { Image(systemName: "location.slash") }
                        .buttonStyle(RoundButton())
                        .accessibilityLabel("Restore real location")
                }
            }
            ProgressLine(fraction: route.total > 0 ? route.done / route.total : 1)
        }
        .padding(.horizontal, Space.m).padding(.top, Space.m).padding(.bottom, Space.m)
        .panel(22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func save() {
        guard let point = picked ?? sim.target else { return }
        sim.savePlace(named: placeName, at: point)
        sim.notice = "Saved \(sim.places.last?.name ?? "place")."
        placeName = ""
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
        case "running":
            // a walk from the Eiffel Tower towards the Louvre, a third of the way along
            var route = Route(points: [paris, .init(latitude: 48.8610, longitude: 2.3000),
                                       .init(latitude: 48.8637, longitude: 2.3132),
                                       .init(latitude: 48.8606, longitude: 2.3376)], speed: 5)
            route.done = route.total * 0.34
            sim.showDemo(route: route)
            camera = .region(.init(center: .init(latitude: 48.8610, longitude: 2.3160),
                                   latitudinalMeters: 4000, longitudinalMeters: 4000))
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
            Group {
                if sim.places.isEmpty {
                    VStack(spacing: Space.m) {
                        Image(systemName: "star").font(.system(size: 34, weight: .ultraLight)).foregroundStyle(.secondary)
                        Text("No saved places yet").font(.headline)
                        Text("Drop a pin on the map, name it and tap Save. It will be here.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(sim.places) { place in
                            Button { choose(place); dismiss() } label: {
                                HStack(spacing: Space.m) {
                                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.mark)
                                        .frame(width: 28, height: 28)
                                        .background(Circle().fill(Color.asphalt))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(place.name).foregroundStyle(.primary)
                                        Text(String(format: "%.4f, %.4f", place.latitude, place.longitude))
                                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 2)
                            }
                            .tint(.primary)   // names in the text color, not the accent
                        }
                        .onDelete { sim.places.remove(atOffsets: $0) }
                    }
                }
            }
            .navigationTitle("Saved places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.fontWeight(.semibold) }
        }
        .tint(.control)
        .presentationDetents([.medium, .large])
    }
}
