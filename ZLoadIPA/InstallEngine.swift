import Foundation
import Minimuxer

// Real on-device install for ZLoadIPA.
//
// This is the same route SideStore uses: a pairing file for this iPhone
// plus a local loopback tunnel (LocalDevVPN / WireGuard + em_proxy), with
// minimuxer (https://github.com/SideStore/minimuxer, open source, pinned
// in project.yml) talking to the device's lockdown services over that
// tunnel: AFC staging (PublicStaging) then installation_proxy install.
//
// Recording safety: this iPhone's UDID is never shown anywhere in the UI.
// It is read silently from the pairing file (lockdown) or fetched live
// through the tunnel (minimuxer fetchUDID), kept in the Keychain, and
// scrubbed out of every status string. The pairing file itself is also
// Keychain-only and never displayed.

struct InstalledApp: Identifiable, Codable {
    var id: String { bundleID }
    var name: String
    var bundleID: String
    var sourceFileName: String
    var installedAt: Date
    var expiry: Date?
}

/// Thread-safe sink for minimuxer's connection-config callbacks.
final class TunnelStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _peerIP: String?
    private var _peerReachable = false

    var peerIP: String? {
        get { lock.withLock { _peerIP } }
        set { lock.withLock { _peerIP = newValue } }
    }
    var peerReachable: Bool {
        get { lock.withLock { _peerReachable } }
        set { lock.withLock { _peerReachable = newValue } }
    }
}

@MainActor
final class InstallEngine: ObservableObject {
    static let shared = InstallEngine()

    @Published var status = "pairing file not loaded"
    @Published var isBusy = false
    @Published var pairingLoaded = false
    @Published var tunnelReady = false
    @Published var installedApps: [InstalledApp] = []

    private let tunnel = TunnelStateBox()
    private var started = false
    private var bound = false

    private var registryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("installed-apps.json")
    }

    private init() {
        // Migrate the old v0.2 visible UDID field into the Keychain and
        // delete it from defaults. It is never displayed again.
        if let old = UserDefaults.standard.string(forKey: "deviceUDID"), !old.isEmpty {
            KeychainStore.save(Data(old.utf8), account: "device-udid")
        }
        UserDefaults.standard.removeObject(forKey: "deviceUDID")

        pairingLoaded = KeychainStore.load(account: "pairing-file") != nil
        if pairingLoaded {
            status = "pairing file saved — turn on the tunnel, then check it"
        }
        loadRegistry()
        Minimuxer.shared.core.setLogging(false)
    }

    // MARK: - Pairing file (Keychain only, never shown)

    func importPairingFile(from source: URL) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: source)
            guard let plist = try PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any] else {
                status = "that file is not a pairing file (not a plist)"
                return
            }
            let lockdownKeys = ["UDID", "SystemBUID", "HostID", "EscrowBag",
                                "HostCertificate", "DeviceCertificate"]
            let rpKeys = ["private_key", "public_key", "identifier"]
            let isLockdown = lockdownKeys.allSatisfy { plist[$0] != nil }
            let isRP = rpKeys.allSatisfy { plist[$0] != nil }
            guard isLockdown || isRP else {
                status = "that file is missing pairing keys — export a fresh pairing file from iloader, SideStore or a computer"
                return
            }
            // Normalize to XML plist text, the form minimuxer starts with.
            let xml = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            KeychainStore.save(xml, account: "pairing-file")
            if let udid = plist["UDID"] as? String, !udid.isEmpty {
                // Read silently, stored silently, never displayed.
                KeychainStore.save(Data(udid.utf8), account: "device-udid")
            }
            pairingLoaded = true
            started = false
            status = "pairing file saved — turn on LocalDevVPN, then check the tunnel"
        } catch {
            status = "pairing import failed: \(Self.scrub(error.localizedDescription))"
        }
    }

    func removePairingFile() {
        KeychainStore.delete(account: "pairing-file")
        KeychainStore.delete(account: "device-udid")
        pairingLoaded = false
        tunnelReady = false
        started = false
        status = "pairing file removed"
    }

    /// This iPhone's UDID, for provisioning only. Never shown in the UI.
    /// Sources, in order: Keychain cache (from the pairing file or a
    /// previous live fetch), then a live fetch through the tunnel.
    func currentUDID() async -> String? {
        if let data = KeychainStore.load(account: "device-udid"),
           let udid = String(data: data, encoding: .utf8), !udid.isEmpty {
            return udid
        }
        guard pairingLoaded else { return nil }
        do {
            try await ensureStarted()
            let udid = try await Minimuxer.shared.core.fetchUDID()
            guard !udid.isEmpty else { return nil }
            KeychainStore.save(Data(udid.utf8), account: "device-udid")
            return udid
        } catch {
            return nil
        }
    }

    // MARK: - Tunnel + minimuxer

    private func bindIfNeeded() async {
        guard !bound else { return }
        bound = true
        let tunnel = self.tunnel
        let binding = ConnectionConfigBinding(
            setTunnelIfaceIp: { _ in },
            setTunnelPeerIp: { tunnel.peerIP = $0 },
            setTunnelPeerSubnetMask: { _ in },
            setTunnelPeerReachable: { tunnel.peerReachable = $0 },
            setTunnelIfaceSubnetMask: { _ in },
            getRemoteServerIp: { "" },
            setRemoteReachable: { _ in },
            getOverrideTunnelPeerIp: { "" },
            setOverrideTunnelPeerReachable: { _ in },
            getConnectionMode: { .localVPN }
        )
        await Minimuxer.shared.core.bindConnectionConfig(binding)
        _ = await Minimuxer.shared.network.start()
    }

    private func ensureStarted() async throws {
        guard let pairingData = KeychainStore.load(account: "pairing-file"),
              let pairingFile = String(data: pairingData, encoding: .utf8) else {
            throw InstallError.noPairingFile
        }
        await bindIfNeeded()
        if !started {
            // em_proxy is the WireGuard loopback server the tunnel app
            // (LocalDevVPN / WireGuard config) connects back to.
            try? await Minimuxer.shared.emproxy.start()
            let mountPath = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0].path
            try await Minimuxer.shared.core.start(
                pairingFile: pairingFile, mountPath: mountPath)
            started = true
        }
    }

    /// Starts minimuxer and checks the tunnel really reaches this iPhone.
    func checkTunnel() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            status = "starting minimuxer…"
            try await ensureStarted()
            status = "checking tunnel…"
            switch await Minimuxer.shared.core.isReady() {
            case .success:
                // Also cache the UDID silently while the tunnel is up.
                _ = await currentUDID()
                tunnelReady = true
                status = "tunnel ready — install and refresh will work"
            case .failure(let error):
                tunnelReady = false
                status = "tunnel not ready: \(Self.scrub(error.description)) — is LocalDevVPN on?"
            }
        } catch {
            tunnelReady = false
            status = "tunnel failed: \(Self.scrub(error.localizedDescription))"
        }
    }

    // MARK: - Install

    /// Really installs a signed IPA on this iPhone: AFC staging through
    /// the tunnel, then installation_proxy. No fake success — minimuxer
    /// throws if the device refuses, and that error is shown.
    @discardableResult
    func install(signedIPA: URL, bundleID: String) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            status = "connecting through tunnel…"
            try await ensureStarted()
            if case .failure(let error) = await Minimuxer.shared.core.isReady() {
                tunnelReady = false
                status = "install blocked: \(Self.scrub(error.description)) — turn on LocalDevVPN and check the tunnel"
                return false
            }
            tunnelReady = true
            status = "sending IPA to this iPhone (AFC)…"
            let bytes = try Data(contentsOf: signedIPA)
            try await Minimuxer.shared.core.sendIpaAfc(
                bundleId: bundleID, ipaBytes: bytes)
            status = "installing on this iPhone…"
            try await Minimuxer.shared.core.installIpa(bundleId: bundleID)
            status = "installed on this iPhone for real"
            return true
        } catch {
            status = "install failed: \(Self.scrub(error.localizedDescription))"
            return false
        }
    }

    // MARK: - Installed registry + refresh bookkeeping

    func recordInstalled(name: String, bundleID: String,
                         sourceFileName: String, expiry: Date?) {
        installedApps.removeAll { $0.bundleID == bundleID }
        installedApps.insert(InstalledApp(
            name: name, bundleID: bundleID, sourceFileName: sourceFileName,
            installedAt: Date(), expiry: expiry), at: 0)
        saveRegistry()
    }

    func forgetInstalled(_ app: InstalledApp) {
        installedApps.removeAll { $0.bundleID == app.bundleID }
        saveRegistry()
    }

    private func loadRegistry() {
        if let data = try? Data(contentsOf: registryURL),
           let decoded = try? JSONDecoder().decode([InstalledApp].self, from: data) {
            installedApps = decoded
        }
    }

    private func saveRegistry() {
        if let data = try? JSONEncoder().encode(installedApps) {
            try? data.write(to: registryURL)
        }
    }

    // MARK: - Recording safety

    /// Strips anything that looks like a UDID or an IP address out of a
    /// status string, so errors can be shown while screen recording.
    static func scrub(_ text: String) -> String {
        var result = text
        let patterns = [
            "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}",          // UDID with dash
            "\\b[0-9A-Fa-f]{40}\\b",                    // old-style UDID
            "\\b\\d{1,3}(\\.\\d{1,3}){3}\\b",            // IPv4 address
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(
                of: pattern, with: "•••", options: .regularExpression)
        }
        return result
    }
}

enum InstallError: LocalizedError {
    case noPairingFile
    var errorDescription: String? {
        "no pairing file saved — import one first (from iloader, SideStore or a computer)"
    }
}
