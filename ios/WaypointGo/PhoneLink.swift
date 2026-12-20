// The connection from this iPhone to its own developer services.
//
// The loopback VPN (WireGuard with em_proxy, see Loopback.swift) makes 10.7.0.1 loop back to this iPhone, so the
// app can talk to the same location service Waypoint uses from the Mac. The pairing
// file that the Mac copies into the app proves that we are allowed to.
//
// Every call blocks until the iPhone answers, so they all run on one background queue.

import Darwin
import Foundation
import IDevice

struct PhoneError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Turns an idevice error into a Swift error, freeing it.
private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ doing: String) throws {
    guard let error else { return }
    let detail = error.pointee.message.map { String(cString: $0) } ?? "error \(error.pointee.code)"
    idevice_error_free(error)
    throw PhoneError(message: "\(doing): \(detail)")
}

enum Files {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let pairing = documents.appendingPathComponent("pairingFile.plist")
    static let ddi = documents.appendingPathComponent("DDI", isDirectory: true)
    static let image = ddi.appendingPathComponent("Image.dmg")
    static let trustcache = ddi.appendingPathComponent("Image.trustcache")
    static let manifest = ddi.appendingPathComponent("BuildManifest.plist")

    static var hasPairing: Bool { FileManager.default.fileExists(atPath: pairing.path) }
    static var hasDeveloperImage: Bool {
        [image, trustcache, manifest].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }
}

final class PhoneLink {
    static let loopbackAddress = "10.7.0.1"
    private static let lockdownPort: UInt16 = 62078

    private let queue = DispatchQueue(label: "waypoint.phone")
    private var remoteServer: OpaquePointer?
    private var location: OpaquePointer?

    /// Runs blocking work on the phone queue.
    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                do { done.resume(returning: try work()) } catch { done.resume(throwing: error) }
            }
        }
    }

    // MARK: Location

    func set(latitude: Double, longitude: Double) async throws {
        try await onQueue {
            do {
                if self.location == nil { try self.open() }
                try check(location_simulation_set(self.location, latitude, longitude), "Setting the location")
            } catch {
                self.close()  // reconnect next time
                throw error
            }
        }
    }

    func clear() async throws {
        try await onQueue {
            defer { self.close() }
            if self.location == nil { try self.open() }
            try check(location_simulation_clear(self.location), "Restoring the real location")
        }
    }

    func disconnect() async {
        _ = try? await onQueue { self.close() }
    }

    /// Mounts the developer disk image if it is not already. It stays until the iPhone restarts.
    /// Returns true if it had to mount it.
    func mountDeveloperImageIfNeeded() async throws -> Bool {
        try await onQueue { try self.mountIfNeeded() }
    }

    // MARK: Connection

    private func provider(label: String) throws -> OpaquePointer {
        guard Files.hasPairing else {
            throw PhoneError(message: "No pairing file yet. Connect this iPhone to Waypoint on your Mac and press Install on iPhone.")
        }
        var pairing: OpaquePointer?
        try check(idevice_pairing_file_read(Files.pairing.path, &pairing), "Reading the pairing file")

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = Self.lockdownPort.bigEndian
        inet_pton(AF_INET, Self.loopbackAddress, &address.sin_addr)

        var provider: OpaquePointer?
        let error = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                idevice_tcp_provider_new($0, pairing, label, &provider)
            }
        }
        try check(error, "Reaching this iPhone (is the WaypointGo tunnel on in WireGuard?)")
        guard let provider else { throw PhoneError(message: "Could not reach this iPhone") }
        return provider
    }

    private func open() throws {
        close()
        let provider = try provider(label: "WaypointGo")

        var proxy: OpaquePointer?
        let proxyError = core_device_proxy_connect(provider, &proxy)
        idevice_provider_free(provider)
        try check(proxyError, "Opening the developer tunnel (is Developer Mode on and the WaypointGo tunnel on in WireGuard?)")

        var rsdPort: UInt16 = 0
        var adapter: OpaquePointer?
        do {
            try check(core_device_proxy_get_server_rsd_port(proxy, &rsdPort), "Finding the developer services")
            try check(core_device_proxy_create_tcp_adapter(proxy, &adapter), "Starting the developer tunnel")
        } catch {
            core_device_proxy_free(proxy)
            throw error
        }

        var stream: OpaquePointer?
        var handshake: OpaquePointer?
        do {
            try check(adapter_connect(adapter, rsdPort, &stream), "Connecting to the developer services")
            try check(rsd_handshake_new(stream, &handshake), "Greeting the developer services")
        } catch {
            adapter_free(adapter)
            throw error
        }

        var server: OpaquePointer?
        do {
            try check(remote_server_connect_rsd(adapter, handshake, &server),
                      "Opening the developer services (is the developer image mounted?)")
        } catch {
            adapter_free(adapter)
            rsd_handshake_free(handshake)
            throw error
        }

        var simulation: OpaquePointer?
        do {
            try check(location_simulation_new(server, &simulation), "Opening location simulation")
        } catch {
            remote_server_free(server)
            throw error
        }
        remoteServer = server
        location = simulation
    }

    private func close() {
        if let location { location_simulation_free(location) }
        if let remoteServer { remote_server_free(remoteServer) }
        location = nil
        remoteServer = nil
    }

    private func mountIfNeeded() throws -> Bool {
        let provider = try provider(label: "WaypointGo-mount")
        defer { idevice_provider_free(provider) }

        var mounter: OpaquePointer?
        try check(image_mounter_connect(provider, &mounter), "Opening the image mounter")
        defer { image_mounter_free(mounter) }

        var images: UnsafeMutablePointer<plist_t?>?
        var count = 0
        try check(image_mounter_copy_devices(mounter, &images, &count), "Checking the developer image")
        if let images { idevice_plist_array_free(images, UInt(count)) }
        if count > 0 { return false }

        guard Files.hasDeveloperImage else {
            throw PhoneError(message: "The developer image is not mounted (this happens after a restart) and the app has no copy of it. Connect to Waypoint on your Mac once.")
        }

        // Personalising the image needs this iPhone's chip ID, read over a lockdown session.
        var chipID: UInt64 = 0
        var lockdown: OpaquePointer?
        try check(lockdownd_connect(provider, &lockdown), "Opening lockdown")
        defer { lockdownd_client_free(lockdown) }
        var pairing: OpaquePointer?
        try check(idevice_pairing_file_read(Files.pairing.path, &pairing), "Reading the pairing file")
        let sessionError = lockdownd_start_session(lockdown, pairing)
        idevice_pairing_file_free(pairing)
        try check(sessionError, "Starting a lockdown session")
        var value: plist_t?
        try check(lockdownd_get_value(lockdown, "UniqueChipID", nil, &value), "Reading the chip ID")
        if let value {
            plist_get_uint_val(value, &chipID)
            plist_free(value)
        }

        let image = try Data(contentsOf: Files.image)
        let trustcache = try Data(contentsOf: Files.trustcache)
        let manifest = try Data(contentsOf: Files.manifest)
        let error = image.withUnsafeBytes { imageBytes in
            trustcache.withUnsafeBytes { trustBytes in
                manifest.withUnsafeBytes { manifestBytes in
                    image_mounter_mount_personalized(
                        mounter, provider,
                        imageBytes.bindMemory(to: UInt8.self).baseAddress, image.count,
                        trustBytes.bindMemory(to: UInt8.self).baseAddress, trustcache.count,
                        manifestBytes.bindMemory(to: UInt8.self).baseAddress, manifest.count,
                        nil, chipID)
                }
            }
        }
        try check(error, "Mounting the developer image (needs internet the first time after a restart)")
        return true
    }
}

/// Whether a loopback tunnel (WireGuard or LocalDevVPN) looks connected, from this iPhone's network interfaces.
func loopbackVPNLooksOn() -> Bool {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return false }
    defer { freeifaddrs(list) }
    var found = false
    for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let name = String(cString: entry.pointee.ifa_name)
        guard name.hasPrefix("utun"), let address = entry.pointee.ifa_addr,
              address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                       nil, 0, NI_NUMERICHOST) == 0, String(cString: host).hasPrefix("10.7.") {
            found = true
        }
    }
    return found
}
