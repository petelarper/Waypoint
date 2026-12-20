import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject var sim: Simulator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var importing = false
    @State private var testing = false
    @State private var result = ""
    @State private var results: [(ok: Bool, text: String)] = []
    @StateObject private var pairing = PhonePairing()
    @State private var update: Date?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    step(Files.hasRemotePairing, "Pairing file",
                         Files.hasRemotePairing ? "Copied from your Mac." :
                            sim.hasPairing ? "This is an older pairing file. Plug this iPhone into your Mac, open Waypoint > Waypoint Go for iPhone and press Copy pairing file again." :
                            "Plug this iPhone into your Mac, open Waypoint and press Install on iPhone. It copies the pairing file here.")
                    pairOnPhone
                    if !Files.hasRemotePairing {
                        Button("Import a pairing file…") { importing = true }
                    }
                } footer: {
                    Text("The pairing file lets this app use the iPhone's developer services. Keep it private.")
                }

                Section {
                    step(sim.vpnOn, "Loopback VPN on",
                         sim.vpnOn ? "This app can reach the iPhone's developer services." :
                            "1. Get the free WireGuard app.\n2. Add the WaypointGo tunnel: tap below and choose WireGuard.\n3. Turn the tunnel on in WireGuard, then come back here.")
                    if !sim.vpnOn {
                        Link("Get WireGuard from the App Store", destination: Loopback.wireGuardStore)
                        ShareLink(item: Loopback.configFile) {
                            Text("Add the WaypointGo tunnel to WireGuard")
                        }
                        Button("I use LocalDevVPN") {
                            openURL(Loopback.localDevVPNEnable)
                        }
                    }
                } footer: {
                    Text("The tunnel only loops a connection back to this iPhone. Nothing leaves the phone. Keep Waypoint Go open, or holding a location, while you use it.")
                }

                Section {
                    step(true, "Developer Mode",
                         "Already on, or this app could not open.")
                    step(Files.hasDeveloperImage, "Developer image saved",
                         Files.hasDeveloperImage ? "The app mounts it again by itself after a restart (needs internet)."
                                                 : "The app downloads it the first time it needs it (about 20 MB).")
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack { Text("Test connection"); Spacer(); if testing { ProgressView() } }
                    }
                    .disabled(testing || !sim.hasPairing)
                    ForEach(Array(results.enumerated()), id: \.offset) { _, line in
                        step(line.ok, line.ok ? "OK" : "Problem", line.text)
                    }
                    if !result.isEmpty { Text(result).font(.footnote) }
                }

                if let update {
                    Section {
                        step(false, "Update ready",
                             "A newer Waypoint Go was published \(update.formatted(date: .abbreviated, time: .shortened)). Plug this iPhone into your Mac and press Install on iPhone in Waypoint.")
                    }
                }

                if let expiry = SigningInfo.expiry {
                    Section {
                        Label {
                            Text("Signed until \(expiry.formatted(date: .abbreviated, time: .shortened))")
                        } icon: {
                            Image(systemName: expiry.timeIntervalSinceNow < 2 * 86400 ? "clock.badge.exclamationmark" : "checkmark.seal")
                        }
                    } footer: {
                        Text("A free Apple ID signs apps for 7 days. Before then, connect to Waypoint on your Mac and press Install on iPhone again. Your saved places are kept.")
                    }
                }
            }
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.fontWeight(.semibold) }
            .refreshable { sim.refreshSetup() }
            .onAppear { sim.refreshSetup() }
            .task { update = await UpdateCheck.newer() }
            .onDisappear { pairing.cancel() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { picked in
                importPairing(picked)
            }
        }
        .tint(.mark)
    }

    /// Pairing with no Mac: the iPhone pairs with the app from Developer Mode settings (iOS 27).
    @ViewBuilder private var pairOnPhone: some View {
        switch pairing.phase {
        case .waiting:
            VStack(alignment: .leading, spacing: 6) {
                HStack { ProgressView(); Text("Waiting for the iPhone to pair…") }
                Text("Open Settings > Privacy & Security > Developer Mode and tap Pair with \(PhonePairing.hostname). Then come back here.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Cancel pairing", role: .cancel) { pairing.cancel() }
        default:
            Button(Files.hasRemotePairing ? "Pair again on this iPhone (no Mac)" : "Pair on this iPhone (no Mac, iOS 27)") {
                pairing.start(keepAlive: sim.keepAlive) {
                    sim.refreshSetup()
                    result = "Paired. Tap Test connection."
                }
            }
            if case .failed(let message) = pairing.phase {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            if pairing.phase == .paired {
                Text("Paired with this iPhone.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func step(_ done: Bool, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.okGreen : Color.secondary)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        sim.refreshSetup()
        result = ""
        results = []
        results = await sim.link.diagnose()
        sim.refreshSetup()
    }

    private func importPairing(_ picked: Result<URL, Error>) {
        do {
            let url = try picked.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try Files.importPairing(try Data(contentsOf: url))
            sim.refreshSetup()
            result = "Pairing file imported."
        } catch {
            result = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// When this copy of the app stops opening, from its embedded provisioning profile.
enum SigningInfo {
    static let expiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()
}
