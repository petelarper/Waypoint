import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject var sim: Simulator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var importing = false
    @State private var testing = false
    @State private var result = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    step(sim.hasPairing, "Pairing file",
                         sim.hasPairing ? "Copied from your Mac." :
                            "Plug this iPhone into your Mac, open Waypoint and press Install on iPhone. It copies the pairing file here.")
                    if !sim.hasPairing {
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
                         Files.hasDeveloperImage ? "The app can mount it again by itself after a restart (needs internet)."
                                                 : "Waypoint on the Mac copies it here. Until then, connect to the Mac after each restart.")
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack { Text("Test connection"); Spacer(); if testing { ProgressView() } }
                    }
                    .disabled(testing || !sim.hasPairing)
                    if !result.isEmpty { Text(result).font(.footnote) }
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
            .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { picked in
                importPairing(picked)
            }
        }
        .tint(.mark)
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
        do {
            let mounted = try await sim.link.mountDeveloperImageIfNeeded()
            result = mounted ? "Connected, and mounted the developer image." : "Connected. Everything is ready."
        } catch {
            result = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func importPairing(_ picked: Result<URL, Error>) {
        do {
            let url = try picked.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
                throw PhoneError(message: "That file is not a pairing file.")
            }
            try data.write(to: Files.pairing, options: .atomic)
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
