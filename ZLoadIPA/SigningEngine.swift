import Combine
import Foundation
import Security
import SideSign

// Real Apple ID signing for ZLoadIPA.
//
// GrandSlam SRP-6a authentication, Apple Developer Portal calls and IPA
// resigning are done by SideSign (https://github.com/SideStore/SideSign),
// an open-source library. ZLoadIPA itself only adds:
//   * the anisette server choice (jkcoxson by default),
//   * GrandSlam app-identity headers (Apple started rejecting unnamed
//     clients with -20970 on 2025-12-25; see GrandSlamIdentityProtocol),
//   * fresh-identity retries when Apple refuses a new anisette identity
//     with -29004,
//   * Keychain storage for the anisette identity and signing certificate.
// The Apple ID password is never stored anywhere.

// MARK: - GrandSlam app identity

/// Adds ZLoadIPA's own identity to GrandSlam requests, the same way
/// SideStore / iloader / LiveContainer name themselves. Without this,
/// gsa.apple.com answers -20970 before the password is even checked.
final class GrandSlamIdentityProtocol: URLProtocol {
    private static let marker = "ZLoadIPAGrandSlamIdentityApplied"
    private var task: URLSessionDataTask?

    override class func canInit(with request: URLRequest) -> Bool {
        guard request.url?.host == "gsa.apple.com" else { return false }
        return URLProtocol.property(forKey: marker, in: request) == nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        var request = (self.request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        URLProtocol.setProperty(true, forKey: Self.marker, in: request)

        request.setValue("ZLoadIPA", forHTTPHeaderField: "X-Apple-Client-App-Name")
        request.setValue("com.ghostmox.zloadipa", forHTTPHeaderField: "X-Apple-I-Client-Bundle-Id")
        request.setValue("com.apple.gs.xcode.auth", forHTTPHeaderField: "X-Apple-App-Info")
        request.setValue("26.0", forHTTPHeaderField: "X-Xcode-Version")

        if let clientInfo = request.value(forHTTPHeaderField: "X-MMe-Client-Info") {
            request.setValue(Self.normalizedClientInfo(clientInfo),
                             forHTTPHeaderField: "X-MMe-Client-Info")
        }
        let serial = request.value(forHTTPHeaderField: "X-Apple-I-SRL-NO") ?? ""
        if serial.isEmpty || serial.allSatisfy({ $0 == "0" }) {
            request.setValue("C02000000000", forHTTPHeaderField: "X-Apple-I-SRL-NO")
        }

        if let body = request.httpBody, let rewritten = Self.rewriteBody(body) {
            request.httpBody = rewritten
        }

        task = URLSession.shared.dataTask(with: request as URLRequest) { [weak self] data, response, error in
            guard let self, let client = self.client else { return }
            if let error {
                client.urlProtocol(self, didFailWithError: error)
                return
            }
            if let response {
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if let data {
                client.urlProtocol(self, didLoad: data)
            }
            client.urlProtocolDidFinishLoading(self)
        }
        task?.resume()
    }

    override func stopLoading() {
        task?.cancel()
    }

    /// `<macOS;` in client-info makes GrandSlam answer HTTP 503, and an
    /// Xcode token gets the request refused. Normalize both.
    static func normalizedClientInfo(_ value: String) -> String {
        var result = value.replacingOccurrences(of: "<macOS;", with: "<Mac OS X;")
        if let range = result.range(of: "com.apple.dt.Xcode/[^)> ]+", options: .regularExpression) {
            result.replaceSubrange(range, with: "com.apple.akd/1.0")
        }
        return result
    }

    /// Injects `capp` / `cbid` into the plist body's `cpd` dictionary.
    static func rewriteBody(_ body: Data) -> Data? {
        guard var root = (try? PropertyListSerialization.propertyList(
            from: body, options: [], format: nil)) as? [String: Any],
              var inner = root["Request"] as? [String: Any],
              var cpd = inner["cpd"] as? [String: Any] else {
            return nil
        }
        cpd["capp"] = "ZLoadIPA"
        cpd["cbid"] = "com.ghostmox.zloadipa"
        let serial = cpd["X-Apple-I-SRL-NO"] as? String ?? ""
        if serial.isEmpty || serial.allSatisfy({ $0 == "0" }) {
            cpd["X-Apple-I-SRL-NO"] = "C02000000000"
        }
        inner["cpd"] = cpd
        root["Request"] = inner
        return try? PropertyListSerialization.data(
            fromPropertyList: root, format: .xml, options: 0)
    }
}

// MARK: - Keychain

enum KeychainStore {
    private static let service = "com.ghostmox.zloadipa"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Signing engine

@MainActor
final class SigningEngine: ObservableObject {
    static let shared = SigningEngine()

    @Published var status: String = "not signed in"
    @Published var isBusy = false
    @Published var accountName: String?
    @Published var teams: [Team] = []
    @Published var selectedTeamID: String?
    @Published var twoFactorPrompt: String?
    @Published var lastSignedIPA: URL?
    @Published var lastSignedBundleID: String?
    @Published var lastSignedName: String?
    @Published var lastSignedExpiry: Date?
    /// Set when Apple says the team already has the maximum certificates.
    /// The UI must ask before anything is revoked.
    @Published var revokeCandidate: (name: String, serial: String)?

    private var authSession: AuthSession?
    private var twoFactorContinuation: CheckedContinuation<TwoFactorResponse, Error>?
    private var pendingSign: (item: IPAItem, anisetteURL: URL)?

    private let portal: DeveloperPortal

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GrandSlamIdentityProtocol.self]
        portal = DeveloperPortal(session: URLSession(configuration: configuration))
        // SideSign verbose logging can print auth material. Keep it off.
        SideSignLogging.setLogging(false)
    }

    var isSignedIn: Bool { authSession != nil }

    var selectedTeam: Team? {
        teams.first { $0.identifier == selectedTeamID } ?? teams.first
    }

    // MARK: Sign in (GrandSlam)

    func signIn(appleID: String, password: String, anisetteURL: URL) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        var identifier = KeychainStore.load(account: "anisette-identifier")
            .flatMap { String(data: $0, encoding: .utf8) }
            .flatMap { UUID(uuidString: $0) } ?? UUID()
        var adiPb = KeychainStore.load(account: "anisette-adi-pb")
        let maxAttempts = 12

        for attempt in 1...maxAttempts {
            do {
                status = attempt == 1
                    ? "fetching anisette data from \(anisetteURL.host ?? anisetteURL.absoluteString)…"
                    : "anisette identity refused, trying a fresh one (\(attempt)/\(maxAttempts))…"
                let manager = AnisetteDataManager(mode: .remote(server: anisetteURL))
                let fetched = try await manager.fetchAnisetteData(
                    identifier: identifier, existingAdiBlob: adiPb)
                var anisette = fetched.data
                anisette.clientInfo = GrandSlamIdentityProtocol.normalizedClientInfo(anisette.clientInfo)

                status = "signing in with GrandSlam…"
                let session = try await portal.authenticate(
                    appleID: appleID,
                    password: password,
                    anisetteData: anisette,
                    xcodeVersion: "26.0",
                    verificationHandler: { [weak self] request in
                        guard let self else { return .cancel }
                        return try await self.handleTwoFactor(request)
                    })

                // Only persist the identity after Apple accepted it.
                KeychainStore.save(Data(identifier.uuidString.utf8),
                                   account: "anisette-identifier")
                if let newAdiPb = fetched.newAdiBlob ?? adiPb {
                    KeychainStore.save(newAdiPb, account: "anisette-adi-pb")
                }

                authSession = session
                accountName = session.account.name.isEmpty ? appleID : session.account.name
                status = "fetching your teams…"
                teams = try await portal.fetchTeams(for: session.account, session: session.session)
                selectedTeamID = teams.first?.identifier
                status = teams.isEmpty
                    ? "signed in, but this Apple ID has no development team"
                    : "signed in as \(accountName ?? appleID)"
                return
            } catch {
                if Self.isRefusedIdentity(error), attempt < maxAttempts {
                    // Apple screens fresh anisette identities and refuses
                    // most of them with -29004. A brand-new identity is
                    // the documented way through; wrong-password errors
                    // are never retried.
                    identifier = UUID()
                    adiPb = nil
                    KeychainStore.delete(account: "anisette-identifier")
                    KeychainStore.delete(account: "anisette-adi-pb")
                    continue
                }
                status = "sign-in failed: \(error.localizedDescription)"
                return
            }
        }
    }

    private static func isRefusedIdentity(_ error: Error) -> Bool {
        if case ServerError.underlyingError(let code, _) = error {
            return code == -29004 || code == -29003
        }
        return error.localizedDescription.contains("-29004")
    }

    func signOut() {
        authSession = nil
        accountName = nil
        teams = []
        selectedTeamID = nil
        status = "not signed in"
    }

    // MARK: Two-factor bridge

    private func handleTwoFactor(_ request: TwoFactorRequest) async throws -> TwoFactorResponse {
        switch request {
        case .selectDeliveryMethod(let preferred, let phoneNumbers):
            if preferred == .sms, let phone = phoneNumbers.first {
                return .requestSMS(phoneID: phone.id)
            }
            if preferred == .voice, let phone = phoneNumbers.first {
                return .requestVoice(phoneID: phone.id)
            }
            return .requestTrustedDevice
        case .trustedDevice:
            return try await promptForCode("enter the code shown on your trusted device")
        case .sms(let phoneNumbers, let activeID, _):
            let number = phoneNumbers.first { $0.id == activeID }?.number ?? "your phone"
            return try await promptForCode("enter the code sent by SMS to \(number)")
        case .voice(let phoneNumbers, let activeID, _):
            let number = phoneNumbers.first { $0.id == activeID }?.number ?? "your phone"
            return try await promptForCode("enter the code from the call to \(number)")
        }
    }

    private func promptForCode(_ prompt: String) async throws -> TwoFactorResponse {
        twoFactorPrompt = prompt
        return try await withCheckedThrowingContinuation { continuation in
            twoFactorContinuation = continuation
        }
    }

    func submitTwoFactorCode(_ code: String) {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(returning: .verificationCode(code))
        twoFactorContinuation = nil
    }

    func cancelTwoFactor() {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(returning: .cancel)
        twoFactorContinuation = nil
    }

    // MARK: Sign an IPA

    /// Signs `item` with the signed-in Apple ID and saves the signed IPA
    /// in Documents/Signed. This iPhone's UDID is resolved silently by
    /// InstallEngine (pairing file / live tunnel fetch, Keychain cache) —
    /// there is no UDID field and it is never displayed, so the Sign tab
    /// is safe to screen-record. Returns true only if signing succeeded.
    @discardableResult
    func sign(item: IPAItem, anisetteURL: URL) async -> Bool {
        guard !isBusy else { return false }
        guard let authSession, let team = selectedTeam else {
            status = "sign in first, then sign the IPA"
            return false
        }
        guard let udid = await InstallEngine.shared.currentUDID() else {
            status = "import a pairing file and check the tunnel first — ZLoadIPA reads this iPhone silently, no UDID typing"
            return false
        }
        pendingSign = (item, anisetteURL)
        isBusy = true
        defer { isBusy = false }

        do {
            let session = authSession.session

            status = "checking certificate…"
            let keyStore = try await obtainCertificate(team: team, session: session)

            status = "checking device registration…"
            let devices = try await portal.fetchDevices(for: team, session: session)
            if !devices.contains(where: { $0.identifier.caseInsensitiveCompare(udid) == .orderedSame }) {
                status = "registering this device with your team…"
                _ = try await portal.registerDevice(
                    name: "ZLoadIPA device", identifier: udid, type: .iPhone,
                    team: team, session: session)
            }

            status = "unpacking IPA…"
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("zloadipa-sign-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDir) }
            let appURL = try FileManager.default.unzipAppBundle(at: item.url, to: workDir)
            guard let app = AppBundle(fileURL: appURL) else {
                throw SignerError.invalidApp(cause: "no readable .app inside the IPA")
            }

            var bundles = [app]
            bundles.append(contentsOf: app.appExtensions)
            var profiles: [ProvisioningProfile] = []
            for bundle in bundles {
                status = "provisioning \(bundle.bundleIdentifier)…"
                let appID = try await obtainAppID(
                    name: bundle.name, bundleIdentifier: bundle.bundleIdentifier,
                    team: team, session: session)
                let profile = try await portal.downloadProvisioningProfile(
                    for: appID, isTeamProfile: true, team: team, session: session)
                profiles.append(profile)
            }

            status = "resigning \(app.name)…"
            let signer = AppBundleSigner(team: team, keyStore: keyStore)
            try await signer.signApp(at: appURL, provisioningProfiles: profiles)

            status = "packing signed IPA…"
            let packed = try FileManager.default.zipAppBundle(at: appURL, compressionLevel: .standard)
            let signedDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Signed", isDirectory: true)
            try FileManager.default.createDirectory(at: signedDir, withIntermediateDirectories: true)
            let base = item.url.deletingPathExtension().lastPathComponent
            let destination = signedDir.appendingPathComponent("\(base)-signed.ipa")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: packed, to: destination)

            lastSignedIPA = destination
            lastSignedBundleID = app.bundleIdentifier
            lastSignedName = app.name
            lastSignedExpiry = profiles.first?.expirationDate
            let expiry = lastSignedExpiry.map {
                " · expires \($0.formatted(date: .abbreviated, time: .omitted))"
            } ?? ""
            status = "signed \(app.name) for real\(expiry) — now install it on this iPhone"
            return true
        } catch {
            if case DeveloperPortalError.tooManyCertificates = error {
                await offerCertificateRevocation(team: team, session: authSession.session)
            } else {
                status = "signing failed: \(InstallEngine.scrub(error.localizedDescription))"
            }
            return false
        }
    }

    private func obtainCertificate(team: Team, session: Session) async throws -> KeyStore {
        // Reuse the certificate ZLoadIPA created before, if Apple still
        // lists it for this team.
        if let p12 = KeychainStore.load(account: "cert-p12"),
           let serialData = KeychainStore.load(account: "cert-serial"),
           let serial = String(data: serialData, encoding: .utf8) {
            let existing = try await portal.fetchCertificates(for: team, session: session)
            if existing.contains(where: { $0.serialNumber == serial || $0.serialNumberHex == serial }) {
                return try KeyStore(p12Data: p12, password: serial)
            }
        }
        status = "creating a signing certificate on your team…"
        let keyStore = try await portal.addCertificate(
            machineName: "ZLoadIPA", to: team, session: session)
        let serial = keyStore.certificate.serialNumber
        if let p12 = try? keyStore.exportP12(password: serial) {
            KeychainStore.save(p12, account: "cert-p12")
            KeychainStore.save(Data(serial.utf8), account: "cert-serial")
        }
        return keyStore
    }

    private func obtainAppID(name: String, bundleIdentifier: String,
                             team: Team, session: Session) async throws -> AppID {
        let existing = try await portal.fetchAppIDs(for: team, session: session)
        if let match = existing.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return match
        }
        // App ID names may only contain letters, numbers and spaces.
        let cleanName = name.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
            .map { Character($0) }
        let appName = cleanName.isEmpty ? "ZLoadIPA App" : String(cleanName)
        return try await portal.addAppID(
            withName: appName, bundleIdentifier: bundleIdentifier,
            team: team, session: session)
    }

    private func offerCertificateRevocation(team: Team, session: Session) async {
        do {
            let certs = try await portal.fetchCertificates(for: team, session: session)
            if let first = certs.first {
                revokeCandidate = (name: first.machineName ?? first.name,
                                   serial: first.serialNumber)
                status = "your team already has the maximum certificates"
            } else {
                status = "signing failed: maximum certificates reached, but none were listed"
            }
        } catch {
            status = "signing failed: \(error.localizedDescription)"
        }
    }

    /// Only ever called after the user confirms in the UI: revoking a
    /// certificate breaks apps signed with it (for example SideStore's).
    func revokeCandidateAndRetry() async {
        guard let candidate = revokeCandidate,
              let authSession, let team = selectedTeam,
              let pending = pendingSign else { return }
        revokeCandidate = nil
        isBusy = true
        do {
            let certs = try await portal.fetchCertificates(for: team, session: authSession.session)
            if let cert = certs.first(where: { $0.serialNumber == candidate.serial }) {
                status = "revoking certificate \(candidate.name)…"
                _ = try await portal.revokeCertificate(cert, for: team, session: authSession.session)
            }
            KeychainStore.delete(account: "cert-p12")
            KeychainStore.delete(account: "cert-serial")
        } catch {
            isBusy = false
            status = "revoke failed: \(error.localizedDescription)"
            return
        }
        isBusy = false
        await sign(item: pending.item, anisetteURL: pending.anisetteURL)
    }
}
