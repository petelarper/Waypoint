// The loopback VPN that lets this app reach the iPhone's own developer services.
//
// The free WireGuard app (App Store) runs a tunnel that sends traffic for 10.7.0.1 to
// 127.0.0.1:51820. em_proxy, running inside this app, answers there and sends each packet
// straight back, so 10.7.0.1 reaches this iPhone. Nothing leaves the phone. SideStore uses
// the same setup. The keys below are em_proxy's public test keys and protect nothing.
// LocalDevVPN, if it is still installed, does the same job without em_proxy.

import EMProxy
import Foundation

enum Loopback {
    static let wireGuardStore = URL(string: "https://apps.apple.com/app/id1441195209")!
    static let localDevVPNEnable = URL(string: "localdevvpn://enable")!

    static let config = """
    [Interface]
    PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
    Address = 10.7.0.10/24

    [Peer]
    PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
    AllowedIPs = 10.7.0.1/32
    Endpoint = 127.0.0.1:51820
    PersistentKeepalive = 25

    """

    /// The tunnel file to share with WireGuard. Its name becomes the tunnel's name there.
    static var configFile: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("WaypointGo.conf")
        try? config.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static var started = false

    /// Starts answering WireGuard on 127.0.0.1:51820. Safe to call more than once.
    static func start() {
        guard !started else { return }
        started = start_emotional_damage("127.0.0.1:51820") == 0
    }
}
