import SwiftUI

@main
struct WaypointGoApp: App {
    @StateObject private var sim = Simulator()

    init() {
        Loopback.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(sim)
        }
    }
}
