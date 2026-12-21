// Renewing and updating Waypoint Go from the iPhone, without a Mac.
//
// A free Apple ID signs apps for 7 days. Like SideStore, Waypoint Go can sign a fresh copy of
// itself with the user's Apple ID (the latest build from the "companion" GitHub release, so this
// also updates it) and install it over its developer tunnel. iOS then closes the app and the new
// copy takes its place, keeping saved places and pairing files.
//
// The Apple ID session (not the password) is kept in Application Support. Waypoint on the Mac
// copies its own session into the app when it installs it, so usually there is nothing to sign
// in to here; signing in on the iPhone works too.

import Foundation
import WaypointSign

@MainActor
final class SelfUpdate: ObservableObject {
    enum State: Equatable { case idle, working(String), needCode, done(String), failed(String) }

    @Published private(set) var state = State.idle
    @Published private(set) var account: String?

    nonisolated static let release = URL(string: "https://github.com/petelarper/Waypoint/releases/download/companion/WaypointGo.ipa")!

    nonisolated static let dataDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Signing", isDirectory: true)
    }()

    /// Where the Mac drops its Apple ID session (Documents is the only folder it can reach).
    private nonisolated static let fromMac = Files.documents.appendingPathComponent(".signing", isDirectory: true)

    private let code = CodeBox()

    init() {
        Self.takeSessionFromMac()
        refresh()
    }

    var busy: Bool {
        if case .working = state { return true }
        return state == .needCode
    }

    func refresh() {
        account = Self.dataDir.path.withCString { dir in
            ws_account(dir).map { pointer in
                defer { ws_string_free(pointer) }
                return String(cString: pointer)
            }
        }
    }

    /// Moves a session copied by the Mac out of Documents, which the Files app can see.
    static func takeSessionFromMac() {
        let manager = FileManager.default
        guard manager.fileExists(atPath: fromMac.path) else { return }
        try? manager.createDirectory(at: dataDir, withIntermediateDirectories: true)
        if let items = manager.enumerator(at: fromMac, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let item as URL in items {
                let relative = item.path.replacingOccurrences(of: fromMac.path + "/", with: "")
                let target = dataDir.appendingPathComponent(relative)
                if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    try? manager.createDirectory(at: target, withIntermediateDirectories: true)
                } else {
                    try? manager.removeItem(at: target)
                    try? manager.copyItem(at: item, to: target)
                }
            }
        }
        try? manager.removeItem(at: fromMac)
    }

    // MARK: Apple ID

    func login(email: String, password: String) {
        state = .working("Signing in to Apple…")
        let box = code
        box.reset()
        let context = Unmanaged.passUnretained(box).toOpaque()
        Task.detached { [weak self] in
            box.onAsk = { Task { @MainActor in self?.state = .needCode } }
            let error = Self.dataDir.path.withCString { dir in
                ws_login(dir, email, password, { context in
                    guard let context else { return nil }
                    return Unmanaged<CodeBox>.fromOpaque(context).takeUnretainedValue().ask()
                }, context)
            }
            let message = Self.take(error)
            await MainActor.run {
                guard let self else { return }
                self.refresh()
                self.state = message.map { .failed($0) } ?? .done("Signed in.")
            }
        }
    }

    func submit(code text: String) {
        state = .working("Checking the code…")
        code.answer(text)
    }

    func cancelCode() {
        code.answer(nil)
        state = .working("Cancelling…")
    }

    func logout() {
        _ = Self.dataDir.path.withCString { Self.take(ws_logout($0)) }
        refresh()
        state = .idle
    }

    // MARK: Renew and update

    /// Downloads the latest build, signs it for this iPhone and installs it over this copy.
    func run(link: PhoneLink) {
        state = .working("Connecting to this iPhone…")
        Task {
            do {
                let device = try await link.identity()
                state = .working("Downloading the latest Waypoint Go…")
                let (downloaded, response) = try await URLSession.shared.download(from: Self.release)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw PhoneError(message: "Downloading Waypoint Go failed. Check the internet connection.")
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("update", isDirectory: true)
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let unsigned = folder.appendingPathComponent("WaypointGo.ipa")
                let signed = folder.appendingPathComponent("WaypointGo-signed.ipa")
                try FileManager.default.moveItem(at: downloaded, to: unsigned)

                state = .working("Signing with your Apple ID…")
                let message = await Task.detached {
                    Self.dataDir.path.withCString { dir in
                        Self.take(ws_sign(dir, unsigned.path, signed.path, device.udid, device.name))
                    }
                }.value
                if let message { throw PhoneError(message: message) }

                state = .working("Installing… Waypoint Go will close and reopen as the new copy.")
                try await link.install(ipa: signed)
                state = .done("Installed. Open Waypoint Go again if it did not reopen.")
            } catch {
                state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private nonisolated static func take(_ error: UnsafeMutablePointer<CChar>?) -> String? {
        guard let error else { return nil }
        defer { ws_string_free(error) }
        return String(cString: error)
    }
}

/// Hands the two-factor code from the screen to the signer, which waits on another thread.
private final class CodeBox: @unchecked Sendable {
    private let lock = NSCondition()
    private var code: String??
    var onAsk: (() -> Void)?

    func reset() {
        lock.lock(); code = nil; lock.unlock()
    }

    /// Called by the signer. Returns a strdup'd code, or nil to give up.
    func ask() -> UnsafeMutablePointer<CChar>? {
        onAsk?()
        lock.lock()
        defer { code = nil; lock.unlock() }
        // Wait for as long as it takes (the app may be in the background while the code is looked up).
        while code == nil { lock.wait() }
        guard let entered = code ?? nil else { return nil }
        return strdup(entered)
    }

    /// A code, or nil to cancel. A code is never replaced by a later cancel.
    func answer(_ text: String?) {
        lock.lock()
        if code == nil || (code ?? nil) == nil { code = .some(text) }
        lock.signal()
        lock.unlock()
    }
}
