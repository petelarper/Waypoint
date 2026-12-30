// The loopback VPN that lets this app reach the iPhone's own developer services.
//
// Clash Mi (App Store), with ios/clashmi-waypoint.yaml, sends 10.7.0.1 back to this iPhone by
// itself. Nothing but DNS lookups (1.1.1.1, 8.8.8.8) goes anywhere it would not without it.
//
// Older setups still work: a WireGuard tunnel sends traffic for 10.7.0.1 to 127.0.0.1:51820, where
// em_proxy (inside this app) sends each packet straight back. So does LocalDevVPN.

import EMProxy
import Foundation

enum Loopback {
    static let clashMiStore = URL(string: "https://apps.apple.com/us/app/clash-mi/id6744321968")!
    static let clashMiProfile = "https://raw.githubusercontent.com/petelarper/Waypoint/main/ios/clashmi-waypoint.yaml"

    private static var started = false

    /// Starts answering WireGuard on 127.0.0.1:51820. Safe to call more than once.
    static func start() {
        guard !started else { return }
        started = start_emotional_damage("127.0.0.1:51820") == 0
    }
}
