// Finds the port this iPhone's remote pairing service listens on.
//
// It is usually 49152, but iOS picks the port, and some iPhones use another one (50022 has been
// seen). So the app asks Bonjour, tries the usual ports, and as a last resort looks through the
// whole range iOS picks from. Each port counts only once something there answers like the pairing
// service, because other devices on the Wi-Fi announce the same Bonjour service.

import Darwin
import dnssd
import Foundation

enum PairingPort {
    private static let usual: [UInt16] = [49152, 50022]
    private static let range: ClosedRange<UInt16> = 49152...65535
    private static let lockdownPort: UInt16 = 62078
    private static let rememberedKey = "remotePairingPort"

    /// Blocks until the port is found. Throws an error that says which part is not working.
    static func find(at host: String) throws -> UInt16 {
        // The first connection after the VPN comes up is sometimes dropped, so give the loop a few tries.
        // Lockdown always listens, so any answer from its port, even a refusal, means the loop works.
        var loop = Probe.silent
        for attempt in 0..<3 {
            loop = probe(host, lockdownPort, timeout: 2)
            if loop.answered { break }
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.6) }
        }
        guard loop.answered else {
            throw PhoneError(message: "The loopback VPN isn't carrying traffic to \(host) (\(loop.text)). "
                + "In Clash Mi, check the Waypoint profile is selected, disconnect and connect again, and make sure no other VPN is on. "
                + "Also allow Waypoint Go in Settings > Privacy & Security > Local Network.")
        }

        let remembered = UInt16(exactly: UserDefaults.standard.integer(forKey: rememberedKey)) ?? 0
        if remembered != 0, isPairingService(host, remembered) { return remembered }

        let announced = BonjourPorts().collect(for: 2)
        var tried: [UInt16] = []
        for port in announced + usual where !tried.contains(port) {
            tried.append(port)
            if isPairingService(host, port) { return remember(port) }
        }

        let open = openPorts(host).filter { !tried.contains($0) }
        for port in open where isPairingService(host, port) { return remember(port) }

        throw PhoneError(message: "The loopback VPN works, but this iPhone isn't accepting developer connections. "
            + "Without Wi-Fi, connect in Airplane Mode: see Setup > Use it on cellular. "
            + "Otherwise check that Developer Mode is on (Settings > Privacy & Security), then restart the iPhone. "
            + "(Port 49152: \(probe(host, 49152, timeout: 1).text). Announced: \(list(announced)). Other open ports: \(list(open)).)")
    }

    private static func remember(_ port: UInt16) -> UInt16 {
        UserDefaults.standard.set(Int(port), forKey: rememberedKey)
        return port
    }

    private static func list(_ ports: [UInt16]) -> String {
        ports.isEmpty ? "none" : ports.prefix(8).map { String($0) }.joined(separator: ", ")
    }

    // MARK: Checking one port

    private enum Probe {
        case open, silent
        case failed(Int32)

        /// Something answered, even if only to refuse.
        var answered: Bool {
            switch self {
            case .open, .failed(ECONNREFUSED), .failed(ECONNRESET): return true
            default: return false
            }
        }

        var text: String {
            switch self {
            case .open: return "open"
            case .silent: return "no answer"
            case .failed(let code): return String(cString: strerror(code))
            }
        }
    }

    private static func probe(_ host: String, _ port: UInt16, timeout: TimeInterval) -> Probe {
        let (fd, result) = connected(host, port, timeout: timeout)
        if let fd { close(fd) }
        return result
    }

    /// A non-blocking socket connected to the port, or why there is none.
    private static func connected(_ host: String, _ port: UInt16, timeout: TimeInterval) -> (Int32?, Probe) {
        let (started, code) = startConnecting(host, port)
        guard let fd = started else { return (nil, .failed(code)) }
        var entry = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&entry, 1, Int32(timeout * 1000)) > 0 else {
            close(fd)
            return (nil, .silent)
        }
        let error = socketError(fd)
        guard error == 0 else {
            close(fd)
            return (nil, .failed(error))
        }
        return (fd, .open)
    }

    private static func startConnecting(_ host: String, _ port: UInt16) -> (Int32?, Int32) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return (nil, errno) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &address.sin_addr)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        let code = errno
        if result != 0 && code != EINPROGRESS {
            close(fd)
            return (nil, code)
        }
        return (fd, 0)
    }

    private static func socketError(_ fd: Int32) -> Int32 {
        var error: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 ? error : errno
    }

    /// Says hello the way a Mac does. The pairing service starts its answer with "RPPairing".
    private static func isPairingService(_ host: String, _ port: UInt16) -> Bool {
        let (connection, _) = connected(host, port, timeout: 1.5)
        guard let fd = connection else { return false }
        defer { close(fd) }
        let magic = Array("RPPairing".utf8)
        let hello = Array(#"{"message":{"plain":{"_0":{"request":{"_0":{"handshake":{"_0":{"hostOptions":{"attemptPairVerify":true},"wireProtocolVersion":19}}}}}}},"originatedBy":"host","sequenceNumber":0}"#.utf8)
        let frame = magic + [UInt8(hello.count >> 8), UInt8(hello.count & 0xff)] + hello
        guard send(fd, frame, frame.count, 0) == frame.count else { return false }

        var answer: [UInt8] = []
        let deadline = Date().addingTimeInterval(2)
        while answer.count < magic.count {
            let left = deadline.timeIntervalSinceNow
            var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard left > 0, poll(&entry, 1, Int32(left * 1000)) > 0 else { return false }
            var buffer = [UInt8](repeating: 0, count: 64)
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { return false }
            answer += buffer.prefix(count)
        }
        return answer.starts(with: magic)
    }

    // MARK: Looking through the range

    /// Every port in the range that accepts a connection. Takes 15 seconds at most.
    private static func openPorts(_ host: String) -> [UInt16] {
        // iOS lets an app open 256 files by default, which is too few to look at many ports at once.
        var limit = rlimit()
        if getrlimit(RLIMIT_NOFILE, &limit) == 0, limit.rlim_cur < 1024 {
            limit.rlim_cur = min(1024, limit.rlim_max)
            setrlimit(RLIMIT_NOFILE, &limit)
            getrlimit(RLIMIT_NOFILE, &limit)
        }
        let batch = limit.rlim_cur >= 1024 ? 400 : 100
        let deadline = Date().addingTimeInterval(15)
        var open: [UInt16] = []
        var next = Int(range.lowerBound)
        while next <= Int(range.upperBound), Date() < deadline {
            let end = min(next + batch - 1, Int(range.upperBound))
            var waiting: [(port: UInt16, fd: Int32)] = []
            for number in next...end {
                let port = UInt16(number)
                if let fd = startConnecting(host, port).0 { waiting.append((port, fd)) }
            }
            let batchEnd = Date().addingTimeInterval(0.3)
            while !waiting.isEmpty {
                let left = batchEnd.timeIntervalSinceNow
                guard left > 0 else { break }
                var entries = waiting.map { pollfd(fd: $0.fd, events: Int16(POLLOUT), revents: 0) }
                guard poll(&entries, nfds_t(entries.count), Int32(left * 1000) + 1) > 0 else { break }
                var still: [(port: UInt16, fd: Int32)] = []
                for (index, item) in waiting.enumerated() {
                    guard entries[index].revents != 0 else { still.append(item); continue }
                    if socketError(item.fd) == 0 { open.append(item.port) }
                    close(item.fd)
                }
                waiting = still
            }
            waiting.forEach { close($0.fd) }
            next = end + 1
        }
        return open
    }
}

/// The ports of every remote pairing service announced nearby, this iPhone's own included.
/// It only looks the ports up and never connects to the devices that announce them.
private final class BonjourPorts {
    private let queue = DispatchQueue(label: "waypoint.bonjour")
    private var lookups: [DNSServiceRef] = []
    private var ports: [UInt16] = []

    func collect(for seconds: TimeInterval) -> [UInt16] {
        let me = Unmanaged.passUnretained(self).toOpaque()
        queue.sync {
            var browser: DNSServiceRef?
            let result = DNSServiceBrowse(&browser, 0, 0, "_remotepairing._tcp", nil, { _, flags, interface, error, name, type, domain, context in
                guard error == 0, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
                      let name, let type, let domain, let context else { return }
                Unmanaged<BonjourPorts>.fromOpaque(context).takeUnretainedValue()
                    .resolve(name, type, domain, interface)
            }, me)
            if result == 0, let browser { start(browser) }
        }
        Thread.sleep(forTimeInterval: seconds)
        return queue.sync {
            // Once a lookup is freed on its own queue, it makes no more calls to this object.
            lookups.forEach { DNSServiceRefDeallocate($0) }
            lookups = []
            return ports
        }
    }

    private func start(_ lookup: DNSServiceRef) {
        lookups.append(lookup)
        DNSServiceSetDispatchQueue(lookup, queue)
    }

    private func resolve(_ name: UnsafePointer<CChar>, _ type: UnsafePointer<CChar>,
                         _ domain: UnsafePointer<CChar>, _ interface: UInt32) {
        var lookup: DNSServiceRef?
        let result = DNSServiceResolve(&lookup, 0, interface, name, type, domain, { _, _, _, error, _, _, port, _, _, context in
            guard error == 0, port != 0, let context else { return }
            let me = Unmanaged<BonjourPorts>.fromOpaque(context).takeUnretainedValue()
            let found = UInt16(bigEndian: port)
            if !me.ports.contains(found) { me.ports.append(found) }
        }, Unmanaged.passUnretained(self).toOpaque())
        if result == 0, let lookup { start(lookup) }
    }
}
