// Pairing without a Mac (iOS 27 and later).
//
// The app announces itself on the network the way a Mac does when it wants to pair
// (a "_remotepairing-pairable-host._tcp" Bonjour service). The iPhone then lists it in
// Settings > Privacy & Security > Developer Mode as "Pair with Waypoint Go". When the user
// taps that, the iPhone connects to the app and they agree on the remote pairing file the
// app uses to open its developer tunnel. Nothing leaves the phone.

import Darwin
import Foundation
import IDevice

@MainActor
final class PhonePairing: ObservableObject {
    enum Phase: Equatable { case idle, waiting, paired, failed(String) }

    @Published private(set) var phase = Phase.idle
    nonisolated static let hostname = "Waypoint Go"

    private var service: NetService?
    private var listener: Int32 = -1
    private var attempt = UUID()

    /// Starts waiting for the iPhone to pair. `keepAlive` keeps the app running while the
    /// user is in Settings.
    func start(keepAlive: KeepAlive, done: @escaping () -> Void) {
        cancel()
        let id = UUID()
        attempt = id
        phase = .waiting
        keepAlive.start()
        Thread.detachNewThread { [weak self] in
            let result = Self.pair { fd, serviceID, txt in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let self, self.attempt == id else { return false }
                        self.listener = fd
                        self.advertise(serviceID: serviceID, port: Self.port(of: fd), txt: txt)
                        return true
                    }
                }
            }
            Task { @MainActor in
                guard let self, self.attempt == id else { return }
                self.stopAdvertising()
                self.listener = -1
                keepAlive.stop()
                switch result {
                case .success:
                    self.phase = .paired
                    done()
                case .failure(let error):
                    self.phase = .failed(error.message)
                }
            }
        }
    }

    func cancel() {
        attempt = UUID()
        stopAdvertising()
        if listener >= 0 {
            Darwin.shutdown(listener, SHUT_RDWR)   // wakes the blocked accept()
            listener = -1
        }
        if phase == .waiting { phase = .idle }
    }

    private func advertise(serviceID: String, port: UInt16, txt: [String: Data]) {
        let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: serviceID, port: Int32(port))
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        self.service = service
    }

    private func stopAdvertising() {
        service?.stop()
        service = nil
    }

    // MARK: The blocking part, on its own thread

    private nonisolated static func pair(ready: (Int32, String, [String: Data]) -> Bool) -> Result<Void, PhoneError> {
        var host: OpaquePointer?
        var serviceID: UnsafeMutablePointer<CChar>?
        var txtBytes: UnsafeMutablePointer<UInt8>?
        var txtLength: UInt = 0
        if let error = pairable_host_prepare(hostname, "Mac17,7", true, &host, &serviceID, &txtBytes, &txtLength, nil) {
            return .failure(message(error, "Getting ready to pair"))
        }
        defer {
            pairable_host_free(host)
            idevice_string_free(serviceID)
            idevice_data_free(txtBytes, txtLength)
        }
        guard let host, let serviceID, let txtBytes,
              let plist = try? PropertyListSerialization.propertyList(
                  from: Data(bytes: txtBytes, count: Int(txtLength)), format: nil) as? [String: Any]
        else { return .failure(PhoneError(message: "Getting ready to pair failed.")) }
        var txt: [String: Data] = [:]
        for (key, value) in plist {
            if let text = value as? String { txt[key] = Data(text.utf8) }
            else if let data = value as? Data { txt[key] = data }
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(PhoneError(message: "Could not open a socket to pair.")) }
        defer { Darwin.close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: INADDR_ANY)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 1) == 0 else {
            return .failure(PhoneError(message: "Could not listen for the iPhone to pair."))
        }

        guard ready(fd, String(cString: serviceID), txt) else { return .failure(PhoneError(message: "Pairing was cancelled.")) }

        let connection = accept(fd, nil, nil)
        guard connection >= 0 else { return .failure(PhoneError(message: "Pairing was cancelled.")) }
        defer { Darwin.close(connection) }

        var pairingFile: OpaquePointer?
        if let error = pairable_host_accept_fd(host, connection, nil, nil, nil, &pairingFile) {
            return .failure(message(error, "Pairing"))
        }
        guard let pairingFile else { return .failure(PhoneError(message: "Pairing finished without a pairing file.")) }
        defer { rp_pairing_file_free(pairingFile) }
        if let error = rp_pairing_file_write(pairingFile, Files.remotePairing.path) {
            return .failure(message(error, "Saving the pairing file"))
        }
        return .success(())
    }

    private nonisolated static func message(_ error: UnsafeMutablePointer<IdeviceFfiError>, _ doing: String) -> PhoneError {
        let detail = error.pointee.message.map { String(cString: $0) } ?? "error \(error.pointee.code)"
        idevice_error_free(error)
        return PhoneError(message: "\(doing) failed: \(detail)")
    }

    private nonisolated static func port(of fd: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        return result == 0 ? UInt16(bigEndian: address.sin_port) : 0
    }
}

/// Tells the user when GitHub has a newer Waypoint Go than this one.
enum UpdateCheck {
    /// When this copy was built (set by build-ipa.sh), 0 for local builds.
    static let built: TimeInterval = {
        let value = Bundle.main.object(forInfoDictionaryKey: "WaypointGoBuilt")
        return (value as? String).flatMap(TimeInterval.init) ?? (value as? NSNumber)?.doubleValue ?? 0
    }()

    /// The date of a newer build on the companion release, if there is one.
    static func newer() async -> Date? {
        guard built > 0,
              let url = URL(string: "https://api.github.com/repos/petelarper/Waypoint/releases/tags/companion"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = release["assets"] as? [[String: Any]],
              let ipa = assets.first(where: { $0["name"] as? String == "WaypointGo.ipa" }),
              let stamp = ipa["updated_at"] as? String,
              let date = ISO8601DateFormatter().date(from: stamp)
        else { return nil }
        // The IPA is uploaded a few minutes after it is built.
        return date.timeIntervalSince1970 > built + 30 * 60 ? date : nil
    }
}
