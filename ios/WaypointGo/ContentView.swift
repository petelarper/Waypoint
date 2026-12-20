import MapKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var sim: Simulator
    @Environment(\.scenePhase) private var scenePhase

    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var picked: CLLocationCoordinate2D?
    @State private var travel = Simulator.Travel.walking
    @State private var showSetup = false
    @State private var showPlaces = false
    @State private var naming = false
    @State private var placeName = ""
    @State private var search = ""

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    if let route = sim.route {
                        MapPolyline(coordinates: route.points).stroke(.blue, lineWidth: 5)
                    }
                    if let target = sim.target {
                        Annotation("Simulated", coordinate: target) {
                            Image(systemName: "location.circle.fill")
                                .font(.title).foregroundStyle(.white, .blue)
                        }
                    }
                    if let picked {
                        Marker("Selected", coordinate: picked).tint(.red)
                    }
                    ForEach(sim.places) { place in
                        Marker(place.name, systemImage: "star.fill", coordinate: place.coordinate).tint(.orange)
                    }
                }
                .mapControls { MapCompass(); MapScaleView() }
                .onTapGesture { location in
                    picked = proxy.convert(location, from: .local)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .safeAreaInset(edge: .top) { statusBar }
            .safeAreaInset(edge: .bottom) { controls }
            .navigationTitle("Waypoint Go")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search for a place")
            .onSubmit(of: .search) { Task { await find() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showPlaces = true } label: { Image(systemName: "star") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSetup = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSetup) { SetupView() }
            .sheet(isPresented: $showPlaces) {
                PlacesView { place in
                    picked = place.coordinate
                    camera = .region(.init(center: place.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
                }
            }
            .alert("Save this place", isPresented: $naming) {
                TextField("Name", text: $placeName)
                Button("Save") { if let picked { sim.savePlace(named: placeName, at: picked) } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .onAppear {
            sim.refreshSetup()
            if !demo() && !sim.hasPairing { showSetup = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sim.refreshSetup() }
        }
    }

    private var statusBar: some View {
        Group {
            if !sim.error.isEmpty {
                Label(sim.error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .onTapGesture { showSetup = true }
            } else if !sim.notice.isEmpty {
                Label(sim.notice, systemImage: "info.circle")
                    .task(id: sim.notice) {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        sim.notice = ""
                    }
            } else if sim.active {
                Label(sim.connected ? "Location is simulated" : "Connecting…",
                      systemImage: sim.connected ? "location.fill" : "hourglass")
            }
        }
        .font(.footnote)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, 4)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let route = sim.route {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: route.total > 0 ? route.done / route.total : 1)
                    HStack {
                        Text(route.finished ? "Arrived" :
                             "\(Int(route.done)) of \(Int(route.total)) m · \(Self.minutes(route.secondsLeft)) left")
                        Spacer()
                        Text("\(Int(sim.speed)) km/h").monospacedDigit()
                    }.font(.footnote)
                    Slider(value: $sim.speed, in: 1...150, step: 1)
                }
            }
            if picked != nil {
                Picker("Travel", selection: $travel) {
                    ForEach(Simulator.Travel.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: travel) { _, mode in sim.speed = mode.defaultSpeed }
            }
            HStack(spacing: 10) {
                if let picked {
                    Button { Task { await sim.teleport(to: picked) } } label: {
                        Label("Teleport", systemImage: "scope").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                    Button { Task { await sim.travel(to: picked, from: nil, by: travel) } } label: {
                        Label(travel == .walking ? "Walk here" : "Drive here",
                              systemImage: travel == .walking ? "figure.walk" : "car.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).disabled(!sim.active)
                    Button { placeName = ""; naming = true } label: { Image(systemName: "star") }
                        .buttonStyle(.bordered)
                } else if !sim.active {
                    Text("Tap the map to choose a place").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            if sim.active {
                HStack(spacing: 10) {
                    if let route = sim.route, !route.finished {
                        Button { sim.setPaused(!route.paused) } label: {
                            Label(route.paused ? "Resume" : "Pause",
                                  systemImage: route.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }
                    Button(role: .destructive) { Task { await sim.stop() } } label: {
                        Label("Stop", systemImage: "location.slash").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .disabled(sim.busy)
        .overlay { if sim.busy { ProgressView() } }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
        .padding(.bottom, 8)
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
        camera = .region(.init(center: paris, latitudinalMeters: 3000, longitudinalMeters: 3000))
        switch args[i + 1] {
        case "setup": showSetup = true
        case "places": showPlaces = true
        case "search":
            search = "Louvre Museum"
            Task { await find() }
        default: picked = paris
        }
        return true
    }

    private func find() async {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = search
        if let item = try? await MKLocalSearch(request: request).start().mapItems.first {
            picked = item.placemark.coordinate
            camera = .region(.init(center: item.placemark.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))
        } else {
            sim.notice = "Nothing found for \(search)."
        }
    }

    static func minutes(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total >= 3600 ? "\(total / 3600) h \(total % 3600 / 60) min" : "\(max(total / 60, 0)) min \(total % 60) s"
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
                    Text("Select a place on the map and press the star to save it.").foregroundStyle(.secondary)
                }
                ForEach(sim.places) { place in
                    Button(place.name) { choose(place); dismiss() }
                }
                .onDelete { sim.places.remove(atOffsets: $0) }
            }
            .navigationTitle("Saved places")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
