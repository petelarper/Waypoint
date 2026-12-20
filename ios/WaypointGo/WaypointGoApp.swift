import SwiftUI

@main
struct WaypointGoApp: App {
    @StateObject private var sim = Simulator()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(sim)
        }
    }
}
