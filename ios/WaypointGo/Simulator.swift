// What the app is doing: holding a fixed location, or moving along a route.
// Like Waypoint on the Mac, the location is sent once a second over one open
// connection, so speed changes apply at once and a dropped connection is reopened.

import CoreLocation
import Foundation
import MapKit

struct Place: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// Position along a path, advanced by whatever the current speed is.
struct Route {
    let points: [CLLocationCoordinate2D]
    private let marks: [Double]   // metres from the start to each point
    var done = 0.0
    var speed: Double             // km/h
    var paused = false

    var total: Double { marks.last ?? 0 }
    var finished: Bool { done >= total }

    init(points: [CLLocationCoordinate2D], speed: Double) {
        self.points = points
        self.speed = speed
        var marks = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            marks.append(marks.last! + CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)))
        }
        self.marks = marks
    }

    mutating func advance(seconds: Double) {
        if !paused { done = min(total, done + speed / 3.6 * seconds) }
    }

    var position: CLLocationCoordinate2D {
        guard points.count > 1 else { return points.first ?? .init() }
        var i = 1
        while i < marks.count - 1 && marks[i] < done { i += 1 }
        let a = points[i - 1], b = points[i], length = marks[i] - marks[i - 1]
        let f = length > 0 ? (done - marks[i - 1]) / length : 1
        return .init(latitude: a.latitude + (b.latitude - a.latitude) * f,
                     longitude: a.longitude + (b.longitude - a.longitude) * f)
    }

    var secondsLeft: Double { (total - done) / max(speed / 3.6, 0.01) }
}

@MainActor
final class Simulator: ObservableObject {
    @Published private(set) var held: CLLocationCoordinate2D?
    @Published private(set) var route: Route?
    @Published private(set) var busy = false
    @Published var error = ""
    @Published var notice = ""
    @Published var speed = 5.0 { didSet { route?.speed = speed } }
    @Published var places: [Place] = [] { didSet { savePlaces() } }

    @Published private(set) var hasPairing = Files.hasPairing
    @Published private(set) var vpnOn = loopbackVPNLooksOn()
    @Published private(set) var connected = false

    let link = PhoneLink()
    let keepAlive = KeepAlive()
    private var ticker: Task<Void, Never>?
    private var lastTick = Date()

    var active: Bool { held != nil || route != nil }
    var target: CLLocationCoordinate2D? { route?.position ?? held }

    init() {
        if let data = UserDefaults.standard.data(forKey: "places"),
           let saved = try? JSONDecoder().decode([Place].self, from: data) {
            places = saved
        }
    }

    func refreshSetup() {
        hasPairing = Files.hasPairing
        vpnOn = loopbackVPNLooksOn()
    }

    // MARK: Actions

    func teleport(to point: CLLocationCoordinate2D) async {
        await start { self.held = point; self.route = nil }
    }

    /// Moves from the current location to `destination`, along roads if asked
    /// (Apple Maps walking directions below 25 km/h, driving above).
    func travel(to destination: CLLocationCoordinate2D, followRoads: Bool) async {
        guard let origin = target else {
            error = "Set a location first, so the route has a starting point."
            return
        }
        busy = true
        var points = [origin, destination]
        if followRoads {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
            request.transportType = speed > 25 ? .automobile : .walking
            do {
                if let found = try await MKDirections(request: request).calculate().routes.first {
                    let polyline = found.polyline
                    var coordinates = [CLLocationCoordinate2D](repeating: .init(), count: polyline.pointCount)
                    polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
                    if coordinates.count > 1 { points = coordinates }
                }
            } catch {
                notice = "No road route found, so going in a straight line."
            }
        }
        busy = false
        let route = Route(points: points, speed: speed)
        await start { self.route = route; self.held = nil }
    }

    func setPaused(_ paused: Bool) { route?.paused = paused }

    /// Ends the route but keeps the phone where the route has got to.
    func holdHere() {
        guard let route else { return }
        held = route.position
        self.route = nil
    }

    /// For Simulator screenshots only: shows `route` as if it were running.
    func showDemo(route: Route) {
        self.route = route
        connected = true
    }

    func stop() async {
        ticker?.cancel()
        ticker = nil
        held = nil
        route = nil
        busy = true
        defer { busy = false }
        do {
            try await link.clear()
            notice = "Back to your real location."
        } catch {
            self.error = describe(error)
        }
        connected = false
        keepAlive.stop()
    }

    /// Mounts the developer image if the iPhone restarted, then sends the first location.
    private func start(_ apply: @escaping () -> Void) async {
        refreshSetup()
        busy = true
        defer { busy = false }
        error = ""
        do {
            if try await link.mountDeveloperImageIfNeeded() {
                notice = "Mounted the developer image."
            }
            let previous = (held, route)
            apply()
            guard let point = target else { return }
            do {
                try await link.set(latitude: point.latitude, longitude: point.longitude)
            } catch {
                (held, route) = previous   // never report a false success
                throw error
            }
            connected = true
            keepAlive.start()
            startTicker()
        } catch {
            connected = false
            self.error = describe(error)
        }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        lastTick = Date()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.tick()
            }
        }
    }

    private func tick() async {
        let now = Date()
        let step = min(now.timeIntervalSince(lastTick), 5)   // no jumps after the phone sleeps
        lastTick = now
        if route != nil && error.isEmpty { route?.advance(seconds: step) }
        guard let point = target else { return }
        do {
            try await link.set(latitude: point.latitude, longitude: point.longitude)
            connected = true
            if !error.isEmpty { error = "" }
        } catch {
            connected = false
            self.error = describe(error)
            refreshSetup()
        }
    }

    // MARK: Places

    func savePlace(named name: String, at point: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        places.append(Place(name: trimmed.isEmpty ? "Saved place" : String(trimmed.prefix(60)),
                            latitude: point.latitude, longitude: point.longitude))
    }

    private func savePlaces() {
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: "places")
        }
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
