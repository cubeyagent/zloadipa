import UIKit
import SwiftUI
import UniformTypeIdentifiers

extension IPAItem {
    var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPAs", isDirectory: true)
            .appendingPathComponent(fileName)
    }
}

// Sign + install + refresh.
//
// Recording safety: there is no UDID field anywhere in this app and the
// UDID is never displayed (InstallEngine reads it silently from the
// pairing file / tunnel and keeps it in the Keychain). While the screen
// is being recorded, the Apple ID email is masked too.
struct SigningView: View {
    @ObservedObject var store: Store
    @ObservedObject var engine = SigningEngine.shared
    @ObservedObject var installer = InstallEngine.shared
    @Binding var itemToSign: IPAItem?

    @AppStorage("appleID") private var appleID = ""
    @State private var password = ""
    @State private var twoFactorCode = ""
    @State private var shareSigned = false
    @State private var importingPairing = false
    @State private var isCaptured = UIScreen.main.isCaptured
    @State private var refreshingAll = false

    private var anisetteURL: URL {
        URL(string: store.effectiveAnisetteURL) ?? URL(string: AnisetteServer.defaultURL)!
    }

    var body: some View {
        NavigationStack {
            Form {
                appleIDSection
                deviceSection
                signSection
                installedSection
                limitsSection
            }
            .navigationTitle("Sign")
            .sheet(isPresented: $shareSigned) {
                if let signed = engine.lastSignedIPA {
                    ShareSheet(url: signed)
                }
            }
            .fileImporter(isPresented: $importingPairing,
                          allowedContentTypes: [.data]) { result in
                if case .success(let url) = result {
                    installer.importPairingFile(from: url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIScreen.capturedDidChangeNotification)) { _ in
                isCaptured = UIScreen.main.isCaptured
            }
            .alert("Two-factor authentication",
                   isPresented: Binding(
                       get: { engine.twoFactorPrompt != nil },
                       set: { if !$0 { engine.cancelTwoFactor() } })) {
                TextField("6-digit code", text: $twoFactorCode)
                    .keyboardType(.numberPad)
                Button("Submit") {
                    engine.submitTwoFactorCode(twoFactorCode)
                    twoFactorCode = ""
                }
                Button("Cancel", role: .cancel) {
                    engine.cancelTwoFactor()
                    twoFactorCode = ""
                }
            } message: {
                Text(engine.twoFactorPrompt ?? "")
            }
            .alert("Maximum certificates",
                   isPresented: Binding(
                       get: { engine.revokeCandidate != nil },
                       set: { if !$0 { engine.revokeCandidate = nil } })) {
                Button("Revoke it and retry", role: .destructive) {
                    Task { await engine.revokeCandidateAndRetry() }
                }
                Button("Keep it", role: .cancel) { engine.revokeCandidate = nil }
            } message: {
                if let candidate = engine.revokeCandidate {
                    Text("Your team already has the maximum signing certificates. Revoking “\(candidate.name)” lets ZLoadIPA create its own, but apps signed with that certificate (for example SideStore) will stop working until they are re-signed. Nothing is revoked unless you tap Revoke.")
                }
            }
        }
    }

    // MARK: Sections

    private var appleIDSection: some View {
        Section("Apple ID (GrandSlam)") {
            if engine.isSignedIn {
                LabeledContent("Signed in",
                               value: isCaptured ? "hidden while recording"
                                                  : (engine.accountName ?? appleID))
                if engine.teams.count > 1 {
                    Picker("Team", selection: $engine.selectedTeamID) {
                        ForEach(engine.teams) { team in
                            Text(team.name).tag(Optional(team.identifier))
                        }
                    }
                } else if let team = engine.teams.first {
                    LabeledContent("Team", value: team.name)
                }
                Button("Sign out", role: .destructive) { engine.signOut() }
            } else {
                if isCaptured {
                    Text("Apple ID hidden while screen recording")
                        .foregroundStyle(.secondary)
                } else {
                    TextField("Apple ID email", text: $appleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                }
                SecureField("Password (never stored)", text: $password)
                    .textContentType(.password)
                Button("Sign in with GrandSlam") {
                    let id = appleID
                    let secret = password
                    password = ""
                    Task {
                        await engine.signIn(appleID: id, password: secret,
                                            anisetteURL: anisetteURL)
                    }
                }
                .disabled(appleID.isEmpty || password.isEmpty || engine.isBusy)
                Text("Sign-in goes to Apple (gsa.apple.com) using anisette data from \(store.effectiveAnisetteURL). Only use an anisette server you trust. Your password is used for this sign-in and never saved.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var deviceSection: some View {
        Section("This iPhone") {
            LabeledContent("Pairing file",
                           value: installer.pairingLoaded ? "saved (hidden)" : "not imported")
            LabeledContent("Tunnel",
                           value: installer.tunnelReady ? "ready" : "not checked")
            Button(installer.pairingLoaded ? "Replace pairing file…" : "Import pairing file…") {
                importingPairing = true
            }
            Button("Check tunnel") {
                Task { await installer.checkTunnel() }
            }
            .disabled(!installer.pairingLoaded || installer.isBusy)
            if installer.pairingLoaded {
                Button("Remove pairing file", role: .destructive) {
                    installer.removePairingFile()
                }
            }
            if installer.isBusy {
                HStack {
                    ProgressView()
                    Text(installer.status).font(.footnote)
                }
            } else {
                Text(installer.status).font(.footnote)
            }
            Text("Install and refresh talk to this iPhone through a local tunnel: import its pairing file once (from iloader, SideStore or a computer) and keep LocalDevVPN on. The pairing file and this iPhone's identifiers stay hidden in the Keychain — nothing here shows them, so this tab is safe to screen-record.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var signSection: some View {
        Section("Sign and install") {
            if let item = itemToSign {
                LabeledContent("IPA", value: item.name)
                Button("Sign \(item.name) with my Apple ID") {
                    Task { await engine.sign(item: item, anisetteURL: anisetteURL) }
                }
                .disabled(!engine.isSignedIn || engine.isBusy)
                Button("Sign and install on this iPhone") {
                    Task { await signAndInstall(item) }
                }
                .disabled(!engine.isSignedIn || engine.isBusy || installer.isBusy
                          || !installer.pairingLoaded)
            } else {
                Text("Pick “Sign with Apple ID” on an IPA in the Library tab.")
                    .foregroundStyle(.secondary)
            }
            if engine.isBusy {
                HStack {
                    ProgressView()
                    Text(engine.status).font(.footnote)
                }
            } else {
                Text(engine.status).font(.footnote)
            }
            if let signed = engine.lastSignedIPA,
               let bundleID = engine.lastSignedBundleID {
                Button("Install on this iPhone") {
                    Task {
                        if await installer.install(signedIPA: signed, bundleID: bundleID),
                           let item = itemToSign {
                            installer.recordInstalled(
                                name: engine.lastSignedName ?? item.name,
                                bundleID: bundleID,
                                sourceFileName: item.fileName,
                                expiry: engine.lastSignedExpiry)
                        }
                    }
                }
                .disabled(installer.isBusy || !installer.pairingLoaded)
                Button("Share signed IPA…") { shareSigned = true }
                Text(signed.lastPathComponent)
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }

    private var installedSection: some View {
        Section("Installed by ZLoadIPA") {
            if installer.installedApps.isEmpty {
                Text("Apps you install from here land in this list with their expiry, ready to refresh before the 7 days run out.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(installer.installedApps) { app in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.headline)
                        Text(expiryText(app))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Refresh") {
                                Task { await refresh(app) }
                            }
                            .disabled(!engine.isSignedIn || engine.isBusy
                                      || installer.isBusy || refreshingAll)
                            Button("Forget", role: .destructive) {
                                installer.forgetInstalled(app)
                            }
                        }
                        .font(.caption)
                    }
                }
                Button("Refresh all") {
                    Task {
                        refreshingAll = true
                        for app in installer.installedApps {
                            await refresh(app)
                        }
                        refreshingAll = false
                    }
                }
                .disabled(!engine.isSignedIn || engine.isBusy
                          || installer.isBusy || refreshingAll)
            }
            Text("Refresh re-signs the original IPA with your Apple ID and installs it again over the old copy, restarting the 7-day clock. It needs you signed in and the tunnel on — your password is never stored, so there is no silent background refresh yet.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var limitsSection: some View {
        Section("Honest limits") {
            Text("Signing and installing are real: GrandSlam sign-in, certificate, App ID, provisioning profile, resigning, then install on this iPhone through the pairing-file tunnel (minimuxer). Free accounts expire after 7 days and have App ID caps — refresh before expiry.")
            Text("Install needs the one-time pairing file and LocalDevVPN on. Without the tunnel, ZLoadIPA can still sign and share the signed IPA, and it says so instead of faking an install.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func signAndInstall(_ item: IPAItem) async {
        guard await engine.sign(item: item, anisetteURL: anisetteURL),
              let signed = engine.lastSignedIPA,
              let bundleID = engine.lastSignedBundleID else { return }
        if await installer.install(signedIPA: signed, bundleID: bundleID) {
            installer.recordInstalled(
                name: engine.lastSignedName ?? item.name,
                bundleID: bundleID,
                sourceFileName: item.fileName,
                expiry: engine.lastSignedExpiry)
        }
    }

    private func refresh(_ app: InstalledApp) async {
        guard let item = store.items.first(where: { $0.fileName == app.sourceFileName }) else {
            installer.status = "refresh needs the original \(app.name) IPA in the Library — re-import it"
            return
        }
        await signAndInstall(item)
    }

    private func expiryText(_ app: InstalledApp) -> String {
        guard let expiry = app.expiry else {
            return "installed \(app.installedAt.formatted(date: .abbreviated, time: .omitted))"
        }
        let days = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: expiry)).day ?? 0
        if days < 0 { return "expired — refresh now" }
        if days == 0 { return "expires today — refresh now" }
        return "expires in \(days) day\(days == 1 ? "" : "s")"
    }
}
