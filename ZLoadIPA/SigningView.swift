import SwiftUI

extension IPAItem {
    var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPAs", isDirectory: true)
            .appendingPathComponent(fileName)
    }
}

struct SigningView: View {
    @ObservedObject var store: Store
    @ObservedObject var engine = SigningEngine.shared
    @Binding var itemToSign: IPAItem?

    @AppStorage("appleID") private var appleID = ""
    @AppStorage("deviceUDID") private var deviceUDID = ""
    @State private var password = ""
    @State private var twoFactorCode = ""
    @State private var shareSigned = false

    private var anisetteURL: URL {
        URL(string: store.effectiveAnisetteURL) ?? URL(string: AnisetteServer.defaultURL)!
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Apple ID (GrandSlam)") {
                    if engine.isSignedIn {
                        LabeledContent("Signed in", value: engine.accountName ?? appleID)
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
                        TextField("Apple ID email", text: $appleID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .textContentType(.username)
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

                Section("This iPhone") {
                    TextField("Device UDID", text: $deviceUDID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Text("iOS does not let apps read their own UDID. Copy it from SideStore/AltStore, a pairing file, or a computer. It is registered on your team so the provisioning profile includes this iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Sign an IPA") {
                    if let item = itemToSign {
                        LabeledContent("IPA", value: item.name)
                        Button("Sign \(item.name) with my Apple ID") {
                            Task {
                                await engine.sign(item: item, anisetteURL: anisetteURL,
                                                  deviceUDID: deviceUDID)
                            }
                        }
                        .disabled(!engine.isSignedIn || engine.isBusy || deviceUDID.isEmpty)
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
                    if let signed = engine.lastSignedIPA {
                        Button("Share signed IPA…") { shareSigned = true }
                        Text(signed.lastPathComponent)
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }

                Section("Honest limits") {
                    Text("Signing is real: GrandSlam sign-in, certificate, App ID, provisioning profile and resigning all happen with your Apple ID. Free accounts expire after 7 days and have App ID caps.")
                    Text("Installing the signed IPA on this same iPhone is not built yet — that needs a pairing file + tunnel (LocalDevVPN/minimuxer style). Until then, share the signed IPA to install it from a computer or another tool. ZLoadIPA does not fake an install button.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Sign")
            .sheet(isPresented: $shareSigned) {
                if let signed = engine.lastSignedIPA {
                    ShareSheet(url: signed)
                }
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
                    Task { await engine.revokeCandidateAndRetry(deviceUDID: deviceUDID) }
                }
                Button("Keep it", role: .cancel) { engine.revokeCandidate = nil }
            } message: {
                if let candidate = engine.revokeCandidate {
                    Text("Your team already has the maximum signing certificates. Revoking “\(candidate.name)” (\(candidate.serial)) lets ZLoadIPA create its own, but apps signed with that certificate (for example SideStore) will stop working until they are re-signed. Nothing is revoked unless you tap Revoke.")
                }
            }
        }
    }
}
