// The connection from this iPhone to its own developer services.
//
// The loopback VPN (WireGuard with em_proxy, see Loopback.swift) makes 10.7.0.1 loop back to this
// iPhone. Through it the app opens the same kind of encrypted tunnel that Xcode and Waypoint on the
// Mac use (Apple's remote pairing, iOS 17 and later), proven by the remote pairing file that the Mac
// copies into the app. Recent iOS versions refuse the older lockdown connection over a VPN (it
// fails with "Broken pipe"), so lockdown is only used, as a fallback, when the app has nothing else.
//
// Every call blocks until the iPhone answers, so they all run on one background queue.

import Darwin
import Foundation
import IDevice
import Network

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
    /// Remote pairing file (public_key, private_key, identifier), made by Waypoint on the Mac.
    static let remotePairing = documents.appendingPathComponent("rpPairingFile.plist")
    /// Older lockdown pairing record, used only when there is no remote pairing file.
    static let pairing = documents.appendingPathComponent("pairingFile.plist")

    /// Developer image for iOS 17 to 26.3, copied by the Mac or downloaded.
    static let ddi = documents.appendingPathComponent("DDI", isDirectory: true)
    /// Developer image for iOS 26.4 and later, downloaded.
    static let cryptexDDI = documents.appendingPathComponent("DDI-Cryptex", isDirectory: true)

    static var hasRemotePairing: Bool { exists(remotePairing) }
    static var hasPairing: Bool { hasRemotePairing || exists(pairing) }
    static var hasDeveloperImage: Bool { DeveloperImage.personalized.isComplete || DeveloperImage.cryptex.isComplete }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Saves a pairing file picked by hand, as whichever kind it is.
    static func importPairing(_ data: Data) throws {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw PhoneError(message: "That file is not a pairing file.")
        }
        if plist["public_key"] != nil && plist["private_key"] != nil {
            try data.write(to: remotePairing, options: .atomic)
        } else if plist["HostID"] != nil || plist["DeviceCertificate"] != nil {
            try data.write(to: pairing, options: .atomic)
        } else {
            throw PhoneError(message: "That file is not a pairing file.")
        }
    }
}

/// The two kinds of developer disk image, and where to get them.
enum DeveloperImage {
    case personalized   // iOS 17 to 26.3, mounted by the image mounter
    case cryptex        // iOS 26.4 and later, installed by cryptexd

    static func forVersion(_ version: String) -> DeveloperImage {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let major = parts.first ?? 0, minor = parts.count > 1 ? parts[1] : 0
        return major > 26 || (major == 26 && minor >= 4) ? .cryptex : .personalized
    }

    var folder: URL { self == .cryptex ? Files.cryptexDDI : Files.ddi }

    var fileNames: [String] {
        let common = ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"]
        return self == .cryptex ? common + ["Image.dmg.cryptex_info", "Image.dmg.root_hash"] : common
    }

    /// The Mac saves the trust cache as Image.trustcache, downloads call it Image.dmg.trustcache.
    func file(_ name: String) -> URL {
        let url = folder.appendingPathComponent(name)
        if name == "Image.dmg.trustcache", !Files.exists(url) {
            let fromMac = folder.appendingPathComponent("Image.trustcache")
            if Files.exists(fromMac) { return fromMac }
        }
        return url
    }

    var isComplete: Bool { fileNames.allSatisfy { Files.exists(file($0)) } }

    private var remoteFolder: String {
        self == .cryptex ? "Xcode_iOS_DDI_Cryptex" : "Xcode_iOS_DDI_Personalized"
    }

    /// Downloads whatever files are missing (about 20 MB the first time).
    func download() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in fileNames where !Files.exists(file(name)) {
            let url = URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/\(remoteFolder)/\(name)")!
            let (temporary, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw PhoneError(message: "Downloading the developer image failed (\(name)). Check the internet connection.")
            }
            let target = folder.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }
}

final class PhoneLink {
    static let loopbackAddress = "10.7.0.1"
    private static let lockdownPort: UInt16 = 62078
    private static let fallbackPairingPort: UInt16 = 49152

    private let queue = DispatchQueue(label: "waypoint.phone")

    // The tunnel. The services below borrow these two, so they stay open until close().
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var remoteServer: OpaquePointer?
    private var location: OpaquePointer?

    /// What the last tunnel attempt connected to, for error messages.
    private var lastEndpoint = ""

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
                if self.location == nil { try self.openLocation() }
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
            if self.location == nil { try self.openLocation() }
            try check(location_simulation_clear(self.location), "Restoring the real location")
        }
    }

    func disconnect() async {
        _ = try? await onQueue { self.close() }
    }

    // MARK: Developer image

    enum ImageState { case mounted, missing(DeveloperImage) }

    /// Mounts the developer disk image if it is not already (it goes away when the iPhone restarts),
    /// downloading it first if the app has no copy. Returns true if it had to mount it.
    func mountDeveloperImageIfNeeded() async throws -> Bool {
        guard case .missing(let kind) = try await onQueue({ try self.imageState() }) else { return false }
        if !kind.isComplete {
            do { try await kind.download() } catch let error as PhoneError { throw error } catch {
                throw PhoneError(message: "The developer image is not mounted (this happens after a restart) and downloading it failed: \(error.localizedDescription)")
            }
        }
        try await onQueue { try self.mount(kind) }
        return true
    }

    /// Step by step, what works and what does not. Shown by Test connection in Setup.
    func diagnose() async -> [(ok: Bool, text: String)] {
        var steps: [(ok: Bool, text: String)] = []
        let vpn = loopbackVPNLooksOn()
        steps.append((vpn, vpn ? "Loopback VPN is on." : "Loopback VPN looks off. Turn on the WaypointGo tunnel in WireGuard."))
        guard Files.hasRemotePairing else {
            steps.append((false, Files.hasPairing
                ? "Only an old pairing file is here. In Waypoint on the Mac, open Waypoint Go for iPhone and press Copy pairing file again."
                : "No pairing file yet. Connect this iPhone to Waypoint on your Mac and press Install on iPhone."))
            return steps
        }
        do {
            try await onQueue { try self.openTunnel() }
            steps.append((true, "Opened the developer tunnel (\(lastEndpoint))."))
        } catch {
            steps.append((false, describe(error)))
            return steps
        }
        do {
            let mounted = try await mountDeveloperImageIfNeeded()
            steps.append((true, mounted ? "Mounted the developer image." : "Developer image is mounted."))
        } catch {
            steps.append((false, describe(error)))
            return steps
        }
        do {
            try await onQueue {
                if self.location == nil { try self.openLocation() }
            }
            steps.append((true, "Location simulation is ready."))
        } catch {
            await disconnect()
            steps.append((false, describe(error)))
        }
        return steps
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: Installing a new copy of this app

    /// This iPhone's UDID and name, which Apple needs to sign the app for it.
    func identity() async throws -> (udid: String, name: String) {
        try await onQueue {
            do {
                try self.openTunnel()
                guard let udid = try self.lockdownString("UniqueDeviceID") else {
                    throw PhoneError(message: "Could not read this iPhone's UDID")
                }
                return (udid, try self.lockdownString("DeviceName") ?? "iPhone")
            } catch {
                self.close()
                throw error
            }
        }
    }

    /// Installs a signed .ipa over the tunnel. Installing this app's own bundle ID replaces it:
    /// iOS closes the app when it is done, keeping its data.
    func install(ipa: URL) async throws {
        try await onQueue {
            do {
                try self.openTunnel()
                let data = try Data(contentsOf: ipa)
                let staging = "PublicStaging"
                let remote = "\(staging)/WaypointGo.ipa"

                var afc: OpaquePointer?
                try check(afc_client_connect_rsd(self.adapter, self.handshake, &afc), "Opening file transfer")
                defer { afc_client_free(afc) }
                if let error = afc_make_directory(afc, staging) { idevice_error_free(error) }  // may exist
                var file: OpaquePointer?
                try check(afc_file_open(afc, remote, AfcWrOnly, &file), "Copying the app to the iPhone")
                let written = data.withUnsafeBytes { bytes in
                    afc_file_write(file, bytes.bindMemory(to: UInt8.self).baseAddress, data.count)
                }
                let closed = afc_file_close(file)
                try check(written, "Copying the app to the iPhone")
                try check(closed, "Copying the app to the iPhone")

                var installer: OpaquePointer?
                try check(installation_proxy_connect_rsd(self.adapter, self.handshake, &installer), "Opening the installer")
                defer { installation_proxy_client_free(installer) }
                let options = plist_new_dict()
                defer { plist_free(options) }
                plist_dict_set_item(options, "CFBundleIdentifier", plist_new_string(Bundle.main.bundleIdentifier ?? ""))
                try check(installation_proxy_install(installer, remote, options), "Installing")
            } catch {
                self.close()
                throw error
            }
        }
    }

    // MARK: Tunnel

    private func openTunnel() throws {
        if adapter != nil && handshake != nil { return }
        closeTunnel()
        guard Files.hasRemotePairing else {
            throw PhoneError(message: "This app needs the newer pairing file. Plug the iPhone into your Mac, open Waypoint > Waypoint Go for iPhone and press Copy pairing file again.")
        }
        var pairing: OpaquePointer?
        try check(rp_pairing_file_read(Files.remotePairing.path, &pairing), "Reading the pairing file")
        defer { rp_pairing_file_free(pairing) }

        var ports = [Self.fallbackPairingPort]
        if let found = RemotePairingPort.find(), found != Self.fallbackPairingPort { ports.insert(found, at: 0) }

        var lastError: Error = PhoneError(message: "Could not open the developer tunnel")
        // The first connection after the VPN comes up is sometimes dropped, so try each port a few times.
        for attempt in 0..<3 {
            for port in ports {
                lastEndpoint = "\(Self.loopbackAddress):\(port)"
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                inet_pton(AF_INET, Self.loopbackAddress, &address.sin_addr)
                var newAdapter: OpaquePointer?
                var newHandshake: OpaquePointer?
                let error = withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), "WaypointGo",
                                                pairing, nil, nil, &newAdapter, &newHandshake)
                    }
                }
                do {
                    try check(error, "Opening the developer tunnel at \(lastEndpoint) (is the WaypointGo tunnel on in WireGuard, and Developer Mode on?)")
                    guard newAdapter != nil, newHandshake != nil else {
                        throw PhoneError(message: "Opening the developer tunnel: no tunnel came back")
                    }
                    adapter = newAdapter
                    handshake = newHandshake
                    return
                } catch {
                    if let newHandshake { rsd_handshake_free(newHandshake) }
                    if let newAdapter { adapter_free(newAdapter) }
                    lastError = error
                }
            }
            if attempt < 2 { Thread.sleep(forTimeInterval: [0.6, 1.5][attempt]) }
        }
        throw lastError
    }

    private func openLocation() throws {
        closeServices()
        if !Files.hasRemotePairing && Files.exists(Files.pairing) {
            return try openLocationOverLockdown()
        }
        do {
            try openTunnel()
            var server: OpaquePointer?
            try check(remote_server_connect_rsd(adapter, handshake, &server),
                      "Opening the developer services (is the developer image mounted?)")
            var simulation: OpaquePointer?
            do {
                try check(location_simulation_new(server, &simulation), "Opening location simulation")
            } catch {
                remote_server_free(server)
                throw error
            }
            remoteServer = server
            location = simulation
        } catch {
            close()
            throw error
        }
    }

    private func closeServices() {
        if let location { location_simulation_free(location) }
        if let remoteServer { remote_server_free(remoteServer) }
        location = nil
        remoteServer = nil
    }

    private func closeTunnel() {
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        handshake = nil
        adapter = nil
    }

    private func close() {
        closeServices()
        closeTunnel()
    }

    // MARK: Developer image over the tunnel

    private func lockdownString(_ key: String) throws -> String? {
        var client: OpaquePointer?
        try check(lockdownd_connect_rsd(adapter, handshake, &client), "Asking the iPhone for its details")
        defer { lockdownd_client_free(client) }
        var value: plist_t?
        try check(lockdownd_get_value(client, key, nil, &value), "Reading \(key)")
        guard let value else { return nil }
        defer { plist_free(value) }
        var text: UnsafeMutablePointer<CChar>?
        plist_get_string_val(value, &text)
        guard let text else { return nil }
        defer { plist_mem_free(text) }
        return String(cString: text)
    }

    private func chipID() throws -> UInt64 {
        var client: OpaquePointer?
        try check(lockdownd_connect_rsd(adapter, handshake, &client), "Asking the iPhone for its details")
        defer { lockdownd_client_free(client) }
        var value: plist_t?
        try check(lockdownd_get_value(client, "UniqueChipID", nil, &value), "Reading the chip ID")
        var id: UInt64 = 0
        if let value {
            plist_get_uint_val(value, &id)
            plist_free(value)
        }
        return id
    }

    private func imageState() throws -> ImageState {
        if !Files.hasRemotePairing && Files.exists(Files.pairing) {
            return try imageStateOverLockdown()
        }
        do {
            try openTunnel()
            let kind = DeveloperImage.forVersion(try lockdownString("ProductVersion") ?? "")
            if kind == .cryptex {
                var installed: UnsafeMutablePointer<InstalledCryptexC>?
                if let error = cryptexd_installed_ddi(adapter, handshake, &installed) {
                    idevice_error_free(error)  // fall back to asking the image mounter
                } else if let installed {
                    cryptexd_free_installed_cryptex(installed)
                    return .mounted
                }
            }
            var mounter: OpaquePointer?
            try check(image_mounter_connect_rsd(adapter, handshake, &mounter), "Opening the image mounter")
            defer { image_mounter_free(mounter) }
            var images: UnsafeMutablePointer<plist_t?>?
            var count = 0
            if let error = image_mounter_copy_devices(mounter, &images, &count) {
                idevice_error_free(error)  // answered "nothing mounted" in its own way
                return .missing(kind)
            }
            if let images { idevice_plist_array_free(images, UInt(count)) }
            return count > 0 ? .mounted : .missing(kind)
        } catch {
            close()
            throw error
        }
    }

    private func mount(_ kind: DeveloperImage) throws {
        do {
            try openTunnel()
            switch kind {
            case .cryptex:
                var assets: OpaquePointer?
                try check(cryptex1_assets_load(kind.folder.path, &assets), "Reading the developer image")
                defer { cryptex1_assets_free(assets) }
                try check(cryptexd_install_ddi(adapter, handshake, assets, nil),
                          "Installing the developer image (needs internet)")
            case .personalized:
                let id = try chipID()
                let image = try Data(contentsOf: kind.file("Image.dmg"))
                let trustcache = try Data(contentsOf: kind.file("Image.dmg.trustcache"))
                let manifest = try Data(contentsOf: kind.file("BuildManifest.plist"))
                var mounter: OpaquePointer?
                try check(image_mounter_connect_rsd(adapter, handshake, &mounter), "Opening the image mounter")
                defer { image_mounter_free(mounter) }
                let error = image.withUnsafeBytes { imageBytes in
                    trustcache.withUnsafeBytes { trustBytes in
                        manifest.withUnsafeBytes { manifestBytes in
                            image_mounter_mount_personalized_rsd(
                                mounter, adapter, handshake,
                                imageBytes.bindMemory(to: UInt8.self).baseAddress, image.count,
                                trustBytes.bindMemory(to: UInt8.self).baseAddress, trustcache.count,
                                manifestBytes.bindMemory(to: UInt8.self).baseAddress, manifest.count,
                                nil, id)
                        }
                    }
                }
                try check(error, "Mounting the developer image (needs internet the first time after a restart)")
            }
        } catch {
            close()
            throw error
        }
    }

    // MARK: Fallback: lockdown with the older pairing file

    private func lockdownProvider(label: String) throws -> OpaquePointer {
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

    private static let lockdownHint = " If this says Broken pipe, this iOS version needs the newer pairing file: press Copy pairing file again in Waypoint on the Mac."

    private func openLocationOverLockdown() throws {
        let provider = try lockdownProvider(label: "WaypointGo")
        var proxy: OpaquePointer?
        let proxyError = core_device_proxy_connect(provider, &proxy)
        idevice_provider_free(provider)
        try check(proxyError, "Opening the developer tunnel." + Self.lockdownHint)
        var rsdPort: UInt16 = 0
        var newAdapter: OpaquePointer?
        do {
            try check(core_device_proxy_get_server_rsd_port(proxy, &rsdPort), "Finding the developer services")
            try check(core_device_proxy_create_tcp_adapter(proxy, &newAdapter), "Starting the developer tunnel")
        } catch {
            core_device_proxy_free(proxy)
            throw error
        }
        var stream: OpaquePointer?
        var newHandshake: OpaquePointer?
        do {
            try check(adapter_connect(newAdapter, rsdPort, &stream), "Connecting to the developer services")
            try check(rsd_handshake_new(stream, &newHandshake), "Greeting the developer services")
        } catch {
            adapter_free(newAdapter)
            throw error
        }
        adapter = newAdapter
        handshake = newHandshake
        var server: OpaquePointer?
        do {
            try check(remote_server_connect_rsd(adapter, handshake, &server),
                      "Opening the developer services (is the developer image mounted?)")
        } catch {
            close()
            throw error
        }
        var simulation: OpaquePointer?
        do {
            try check(location_simulation_new(server, &simulation), "Opening location simulation")
        } catch {
            remote_server_free(server)
            close()
            throw error
        }
        remoteServer = server
        location = simulation
    }

    /// With only the older pairing file, mounting is left to the Mac; this just checks.
    private func imageStateOverLockdown() throws -> ImageState {
        let provider = try lockdownProvider(label: "WaypointGo-mount")
        defer { idevice_provider_free(provider) }
        var mounter: OpaquePointer?
        try check(image_mounter_connect(provider, &mounter), "Opening the image mounter." + Self.lockdownHint)
        defer { image_mounter_free(mounter) }
        var images: UnsafeMutablePointer<plist_t?>?
        var count = 0
        try check(image_mounter_copy_devices(mounter, &images, &count), "Checking the developer image")
        if let images { idevice_plist_array_free(images, UInt(count)) }
        if count > 0 { return .mounted }
        throw PhoneError(message: "The developer image is not mounted (this happens after a restart). Connect to Waypoint on your Mac and press Copy pairing file again.")
    }
}

/// Finds the port the iPhone's remote pairing service listens on, which it announces over Bonjour.
enum RemotePairingPort {
    static func find(timeout: TimeInterval = 3) -> UInt16? {
        let queue = DispatchQueue(label: "waypoint.bonjour")
        let done = DispatchSemaphore(value: 0)
        var port: UInt16?
        var connection: NWConnection?
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { results, _ in
            guard connection == nil else { return }
            // This iPhone's own service shows up on the loopback interface.
            guard let result = results.first(where: { found in found.interfaces.contains { $0.name.hasPrefix("lo") } }) ?? results.first
            else { return }
            let probe = NWConnection(to: result.endpoint, using: parameters)
            connection = probe
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready, .waiting:
                    if case .hostPort(_, let found) = probe.currentPath?.remoteEndpoint, found.rawValue != 0 {
                        port = found.rawValue
                        done.signal()
                    }
                case .failed: done.signal()
                default: break
                }
            }
            probe.start(queue: queue)
        }
        browser.start(queue: queue)
        _ = done.wait(timeout: .now() + timeout)
        return queue.sync {
            browser.cancel()
            connection?.cancel()
            return port
        }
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
