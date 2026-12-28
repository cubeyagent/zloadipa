import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct IPAItem: Identifiable, Codable {
    var id = UUID()
    var name: String
    var fileName: String
    var bytes: Int64
    var sha256: String
    var added: Date
}

struct AnisetteServer: Identifiable, Hashable {
    var id: String { url }
    var name: String
    var url: String
    static let all: [AnisetteServer] = [
        .init(name: "jkcoxson (default)", url: "https://mac-ani.jkcoxson.com"),
        .init(name: "jkcoxson Windows ADI", url: "https://ani.jkcoxson.com"),
        .init(name: "SideStore", url: "https://ani.sidestore.io"),
        .init(name: "SideStore (New)", url: "https://new.ani.sidestore.io"),
    ]
    static let defaultURL = "https://mac-ani.jkcoxson.com"
}

@MainActor
final class Store: ObservableObject {
    @Published var items: [IPAItem] = []
    @Published var status = "ready"
    @AppStorage("anisetteURL") var anisetteURL = AnisetteServer.defaultURL
    @AppStorage("customAnisetteURL") var customAnisetteURL = ""

    var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPAs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    var indexURL: URL { dir.appendingPathComponent("index.json") }

    init() { load() }

    func load() {
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([IPAItem].self, from: data) {
            items = decoded
        }
    }
    func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: indexURL) }
    }
    func url(for item: IPAItem) -> URL { dir.appendingPathComponent(item.fileName) }

    func importIPA(_ source: URL) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: source)
            guard data.count > 4, data[0] == 0x50, data[1] == 0x4B else {
                status = "not a zip/ipa file"; return
            }
            let name = source.deletingPathExtension().lastPathComponent
            var fileName = source.lastPathComponent
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(fileName).path) {
                fileName = "\(name)-\(Int(Date().timeIntervalSince1970)).ipa"
            }
            try data.write(to: dir.appendingPathComponent(fileName))
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            items.insert(IPAItem(name: name, fileName: fileName,
                                 bytes: Int64(data.count), sha256: hash, added: Date()), at: 0)
            save()
            status = "added \(name)"
        } catch {
            status = "import failed: \(error.localizedDescription)"
        }
    }

    func delete(_ item: IPAItem) {
        try? FileManager.default.removeItem(at: url(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    var effectiveAnisetteURL: String {
        let c = customAnisetteURL.trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? anisetteURL : c
    }

    func testAnisette() async {
        let base = effectiveAnisetteURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/v3/client_info") else {
            status = "bad anisette url"; return
        }
        status = "testing anisette…"
        do {
            var req = URLRequest(url: url); req.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let preview = String(data: data.prefix(160), encoding: .utf8) ?? "\(data.count) bytes"
            status = code == 200 ? "anisette ok: \(preview)" : "anisette http \(code): \(preview)"
        } catch {
            status = "anisette unreachable: \(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject var store = Store()
    @State var importing = false
    @State var shareItem: IPAItem?
    @State var itemToSign: IPAItem?
    @State var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            library.tag(0).tabItem { Label("Library", systemImage: "shippingbox") }
            SigningView(store: store, itemToSign: $itemToSign)
                .tag(1).tabItem { Label("Sign", systemImage: "signature") }
            settings.tag(2).tabItem { Label("Anisette", systemImage: "server.rack") }
            about.tag(3).tabItem { Label("About", systemImage: "info.circle") }
        }
        .tint(.blue)
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data, .data]) { result in
            if case .success(let url) = result { store.importIPA(url) }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(url: store.url(for: item))
        }
    }

    var library: some View {
        NavigationStack {
            List {
                Section {
                    Button { importing = true } label: {
                        Label("Import IPA", systemImage: "plus.circle.fill")
                    }
                    Text(store.status).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Your IPAs (\(store.items.count))") {
                    if store.items.isEmpty {
                        Text("No IPAs yet. Import one, then sign it with your Apple ID in the Sign tab.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            Text("\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.added.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("sha256 \(String(item.sha256.prefix(16)))…")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            HStack {
                                Button("Sign with Apple ID") {
                                    itemToSign = item
                                    selectedTab = 1
                                }
                                Button("Share…") { shareItem = item }
                            }
                            .font(.caption)
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.delete(item) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("ZLoadIPA")
        }
    }

    var settings: some View {
        NavigationStack {
            Form {
                Section("Anisette server") {
                    Picker("Server", selection: $store.anisetteURL) {
                        ForEach(AnisetteServer.all) { s in Text(s.name).tag(s.url) }
                    }
                    TextField("Custom URL (overrides picker)", text: $store.customAnisetteURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                    Text("Using: \(store.effectiveAnisetteURL)")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Test server") { Task { await store.testAnisette() } }
                    Text(store.status).font(.footnote)
                }
                Section {
                    Text("Only use an anisette server you trust. It takes part in Apple sign-in when you sign an IPA. Default is jkcoxson.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Anisette")
        }
    }

    var about: some View {
        NavigationStack {
            List {
                Section("ZLoadIPA 0.3.0 build 3") {
                    Text("Open-source IPA signer and installer by GhostMox + Dotzy. GrandSlam sign-in, certificate, provisioning and resigning use the open-source SideSign library; on-device install and refresh use the open-source minimuxer library over a pairing-file tunnel; anisette defaults to jkcoxson.")
                }
                Section("Honest limits") {
                    Text("Signing, installing and refreshing are real. Install needs a one-time pairing file import and LocalDevVPN on; without the tunnel ZLoadIPA says so and can still share the signed IPA — no fake install button. There is no UDID field: this iPhone is read silently and identifiers are never shown, so the app is safe to screen-record.")
                    Text("Your Apple ID password is never stored. The anisette identity and signing certificate are kept in the Keychain.")
                    Text("Free Apple ID sideloading has Apple's limits: 7-day expiry, App ID caps, certificate caps. No trick removes those.")
                }
            }
            .navigationTitle("About")
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
