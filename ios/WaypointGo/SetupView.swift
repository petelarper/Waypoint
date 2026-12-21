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
    @StateObject private var updater = SelfUpdate()
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""

    private var ready: Bool { Files.hasRemotePairing && sim.vpnOn }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    summary
                    group("Connect") { connectSteps }
                    group("Check") { testCard }
                    group("Renew without a Mac") { renewCard }
                    group("About") { aboutCard }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(UIColor.systemGroupedBackground))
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

    // MARK: Layout helpers

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: title)
            VStack(alignment: .leading, spacing: Space.l) { content() }
                .card()
        }
    }

    private func stepRow<Actions: View>(_ done: Bool, _ title: String, _ detail: String,
                                        @ViewBuilder _ actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(done ? Color.okGreen : Color.secondary.opacity(0.6))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions()
            }
            Spacer(minLength: 0)
        }
    }

    private func stepRow(_ done: Bool, _ title: String, _ detail: String) -> some View {
        stepRow(done, title, detail) { EmptyView() }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: Space.m)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                Image(systemName: ready ? "checkmark.seal.fill" : "slider.horizontal.3")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(ready ? Color.okGreen : Color.mark)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ready ? "Ready to simulate" : "Almost there").font(.title3.weight(.semibold))
                    Text(ready ? "Pick a place on the map and tap Set location."
                               : "Finish the steps below, then tap Test connection.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if update != nil {
                Divider().padding(.vertical, Space.xs)
                HStack(spacing: Space.s) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.mark)
                    Text("A newer Waypoint Go is ready. Use Renew and update now below.")
                        .font(.footnote)
                }
            }
        }
        .card()
    }

    // MARK: Connect

    @ViewBuilder private var connectSteps: some View {
        stepRow(Files.hasRemotePairing, "Pairing file",
                Files.hasRemotePairing ? "Copied from your Mac." :
                    sim.hasPairing ? "This is an older pairing file. Plug this iPhone into your Mac, open Waypoint › Waypoint Go for iPhone and press Copy pairing file again." :
                    "Plug this iPhone into your Mac, open Waypoint and press Install on iPhone. It copies the pairing file here.") {
            pairOnPhone
            if !Files.hasRemotePairing {
                Button("Import a pairing file…") { importing = true }
                    .buttonStyle(SoftButton())
            }
        }
        Divider()
        stepRow(sim.vpnOn, "Loopback VPN",
                sim.vpnOn ? "On. This app can reach the iPhone's developer services." :
                    "Install the free WireGuard app, add the WaypointGo tunnel to it, and turn the tunnel on. It only loops a connection back to this iPhone.") {
            if !sim.vpnOn {
                Button("Get WireGuard from the App Store") { openURL(Loopback.wireGuardStore) }
                    .buttonStyle(SoftButton())
                ShareLink(item: Loopback.configFile) { Text("Add the WaypointGo tunnel to WireGuard") }
                    .buttonStyle(SoftButton())
                Button("I use LocalDevVPN") { openURL(Loopback.localDevVPNEnable) }
                    .buttonStyle(SoftButton())
            }
        }
        Divider()
        stepRow(Files.hasDeveloperImage, "Developer image",
                Files.hasDeveloperImage ? "Saved. The app mounts it again after a restart (needs internet)."
                                        : "The app downloads it the first time it needs it (about 20 MB).")
    }

    /// Pairing with no Mac: the iPhone pairs with the app from Developer Mode settings (iOS 27).
    @ViewBuilder private var pairOnPhone: some View {
        switch pairing.phase {
        case .waiting:
            HStack(spacing: Space.s) {
                ProgressView()
                Text("Waiting for the iPhone to pair…").font(.footnote.weight(.medium))
            }
            note("Open Settings › Privacy & Security › Developer Mode and tap Pair with \(PhonePairing.hostname). Then come back here.")
            Button("Cancel pairing") { pairing.cancel() }
                .buttonStyle(SoftButton())
        default:
            Button(Files.hasRemotePairing ? "Pair again on this iPhone" : "Pair on this iPhone (no Mac, iOS 27)") {
                pairing.start(keepAlive: sim.keepAlive) {
                    sim.refreshSetup()
                    result = "Paired. Tap Test connection."
                }
            }
            .buttonStyle(SoftButton())
            if case .failed(let message) = pairing.phase { note(message) }
            if pairing.phase == .paired { note("Paired with this iPhone.") }
        }
    }

    // MARK: Check

    @ViewBuilder private var testCard: some View {
        Button {
            Task { await test() }
        } label: {
            HStack(spacing: Space.s) {
                if testing { ProgressView().tint(.white) }
                Text(testing ? "Testing…" : "Test connection")
            }
        }
        .buttonStyle(PrimaryButton())
        .disabled(testing || !sim.hasPairing)
        ForEach(Array(results.enumerated()), id: \.offset) { _, line in
            HStack(alignment: .top, spacing: Space.m) {
                Image(systemName: line.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(line.ok ? Color.okGreen : Color.mark)
                    .frame(width: 26)
                Text(line.text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        if !result.isEmpty { note(result) }
    }

    // MARK: Renew

    /// Signing a fresh copy of the app on the iPhone, which renews it and updates it.
    @ViewBuilder private var renewCard: some View {
        if let account = updater.account {
            infoRow("Apple ID", account)
        } else {
            VStack(spacing: Space.s) {
                TextField("Apple ID email", text: $email)
                    .textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .softField()
                SecureField("Password", text: $password).textContentType(.password)
                    .softField()
                Button("Sign in") {
                    updater.login(email: email.trimmingCharacters(in: .whitespaces), password: password)
                    password = ""
                }
                .buttonStyle(SoftButton())
                .disabled(email.isEmpty || password.isEmpty || updater.busy)
            }
        }
        if updater.state == .needCode {
            VStack(spacing: Space.s) {
                TextField("Code Apple sent to your devices", text: $code)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .softField()
                Button("Send code") { updater.submit(code: code); code = "" }
                    .buttonStyle(PrimaryButton())
                    .disabled(code.count < 6)
                Button("Text me the code instead") { updater.submit(code: "sms") }
                    .buttonStyle(SoftButton())
                Button("Cancel sign-in") { updater.cancelCode() }
                    .buttonStyle(SoftButton())
            }
        }
        Button {
            updater.run(link: sim.link)
        } label: {
            HStack(spacing: Space.s) {
                if case .working = updater.state { ProgressView().tint(.white) }
                Text("Renew and update now")
            }
        }
        .buttonStyle(PrimaryButton())
        .disabled(updater.account == nil || updater.busy || !Files.hasRemotePairing)
        switch updater.state {
        case .working(let text), .done(let text), .failed(let text): note(text)
        default: EmptyView()
        }
        if updater.account != nil && !updater.busy {
            Button("Sign out of Apple ID") { updater.logout() }
                .buttonStyle(SoftButton(tint: .mark))
        }
        note("Signs the latest Waypoint Go from GitHub with your Apple ID and installs it over this one. Needs internet and the WaypointGo tunnel on. Your password goes only to Apple and is not saved.")
    }

    // MARK: About

    @ViewBuilder private var aboutCard: some View {
        infoRow("Release", AppInfo.version)
        if let built = AppInfo.built {
            infoRow("Built", built.formatted(date: .abbreviated, time: .shortened))
        }
        if let expiry = SigningInfo.expiry {
            infoRow("Signed until", expiry.formatted(date: .abbreviated, time: .shortened))
            note("A free Apple ID signs apps for 7 days. Before then, press Renew and update now (or Install on iPhone in Waypoint on your Mac). Your saved places are kept.")
        }
    }

    // MARK: Actions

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
