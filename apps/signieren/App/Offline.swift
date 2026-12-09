import Network
import Security
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Zip
import Zsign

// Offline signing: the home server hands out a signing kit once; with it the app signs an IPA on the iPhone.

struct OfflineError: LocalizedError {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

// MARK: Keychain (key, cert, profile never leave it except as temp files during signing)

enum OfflineKit {
    struct Kit: Decodable { var key, cert, profile, expires: String }

    private static let names = ["key", "cert", "profile", "expires"]

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "offline-kit",
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
    }

    static func save(_ k: Kit) throws {
        for (n, v) in [("key", k.key), ("cert", k.cert), ("profile", k.profile), ("expires", k.expires)] {
            SecItemDelete(query(n) as CFDictionary)
            var q = query(n)
            q[kSecValueData as String] = Data(v.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
                remove()
                throw OfflineError("Schlüsselbund: Speichern fehlgeschlagen.")
            }
        }
    }

    static func load(_ name: String) -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func remove() { names.forEach { SecItemDelete(query($0) as CFDictionary) } }

    static var expires: String? { load("expires") }

    /// GET /api/offline-kit and store it.
    static func fetch() async throws {
        let (code, d) = try await Server.send("GET", "/api/offline-kit")
        if let e = Server.failure(code, d) { throw OfflineError(e) }
        try save(try JSONDecoder().decode(Kit.self, from: d))
    }
}

// MARK: Tweaks for offline use (public release assets, same catalog the server reads)

enum OfflineTweaks {
    struct Item: Decodable, Identifiable { var id, name, url: String; var param: String? }
    private struct Catalog: Decodable { var tweaks: [Item] }

    private static let catalogURL = URL(string: "https://github.com/atakan72/esign-tweaks/releases/download/latest/tweaks.json")!

    static let dir: URL = {
        var u = URL.applicationSupportDirectory.appendingPathComponent("OfflineTweaks", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()

    static func file(_ id: String) -> URL { dir.appendingPathComponent(id + ".dylib") }

    static func installed() -> [Item] {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("tweaks.json")),
              let c = try? JSONDecoder().decode(Catalog.self, from: d) else { return [] }
        return c.tweaks.filter { FileManager.default.fileExists(atPath: file($0.id).path) }
    }

    /// Downloads every catalog dylib that needs no per-app parameter; returns how many.
    static func download() async throws -> Int {
        let (data, _) = try await URLSession.shared.data(from: catalogURL)
        let cat = try JSONDecoder().decode(Catalog.self, from: data)
        var n = 0
        for t in cat.tweaks where t.param == nil && t.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
            guard let u = URL(string: t.url) else { continue }
            let (d, _) = try await URLSession.shared.data(from: u)
            guard [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe]].contains(Array(d.prefix(4))) else { continue }  // Mach-O only
            try d.write(to: file(t.id), options: .atomic)
            n += 1
        }
        try data.write(to: dir.appendingPathComponent("tweaks.json"), options: .atomic)
        return n
    }
}

// MARK: Signing

enum OfflineSigner {
    struct Result { var ipa: URL; var bundle: String; var name: String; var version: String }

    /// Same rule as the server: com.atakan. + original ID (+ fixed random PPQ suffix per original ID, so updates keep their data).
    static func newBundleID(_ orig: String, ppq: Bool) -> String {
        let base = orig.hasPrefix("com.atakan.") ? orig
            : "com.atakan." + orig.replacingOccurrences(of: "[^A-Za-z0-9.-]", with: "-", options: .regularExpression)
        guard ppq, !orig.hasPrefix("com.atakan.signieren") else { return base }
        var known = UserDefaults.standard.dictionary(forKey: "offlinePPQ") as? [String: String] ?? [:]
        if known[orig] == nil {
            known[orig] = String((0..<6).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! })
            UserDefaults.standard.set(known, forKey: "offlinePPQ")
        }
        return base + "." + known[orig]!
    }

    static func sign(ipa: URL, name: String, ppq: Bool, tweaks: [String], status: @escaping (String) -> Void) async throws -> Result {
        try await Task.detached { try run(ipa, name, ppq, tweaks, status) }.value
    }

    private static func run(_ ipa: URL, _ name: String, _ ppq: Bool, _ tweaks: [String], _ status: (String) -> Void) throws -> Result {
        let fm = FileManager.default
        guard let key = OfflineKit.load("key"), let prov = OfflineKit.load("profile").flatMap({ Data(base64Encoded: $0) }) else {
            throw OfflineError("Offline-Signieren ist nicht eingerichtet.")
        }
        let tmp = fm.temporaryDirectory
        for old in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where old.hasPrefix("offline-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(old))
        }
        let work = tmp.appendingPathComponent("offline-" + UUID().uuidString)
        let prot: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: prot)

        status("Entpacken …")
        let scoped = ipa.startAccessingSecurityScopedResource()
        defer { if scoped { ipa.stopAccessingSecurityScopedResource() } }
        let zip = work.appendingPathComponent("in.zip")  // Zip only takes .zip
        try fm.copyItem(at: ipa, to: zip)
        let x = work.appendingPathComponent("x")
        try Zip.unzipFile(zip, destination: x, overwrite: true, password: nil)
        try? fm.removeItem(at: zip)
        let payload = x.appendingPathComponent("Payload")
        guard let appName = try fm.contentsOfDirectory(atPath: payload.path).first(where: { $0.hasSuffix(".app") }) else {
            throw OfflineError("Keine App in der IPA gefunden.")
        }
        let app = payload.appendingPathComponent(appName)
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
              let orig = info["CFBundleIdentifier"] as? String, let exe = info["CFBundleExecutable"] as? String else {
            throw OfflineError("Info.plist der App nicht lesbar.")
        }
        let title = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appName
        let version = (info["CFBundleShortVersionString"] as? String) ?? "1"
        let bundle = newBundleID(orig, ppq: ppq)

        if !tweaks.isEmpty {
            status("Tweaks einfügen …")
            let frameworks = app.appendingPathComponent("Frameworks")
            try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
            for t in tweaks {
                let dst = frameworks.appendingPathComponent(t + ".dylib")
                try? fm.removeItem(at: dst)
                try fm.copyItem(at: OfflineTweaks.file(t), to: dst)
                guard Zsign.injectDyLib(appExecutable: app.appendingPathComponent(exe).path, with: "@executable_path/Frameworks/\(t).dylib", weak: false) else {
                    throw OfflineError("Tweak „\(t)“ ließ sich nicht einfügen.")
                }
            }
        }

        status("Signieren …")
        let secrets = tmp.appendingPathComponent("offline-" + UUID().uuidString)  // swept like the work dirs if we are killed
        try fm.createDirectory(at: secrets, withIntermediateDirectories: true, attributes: prot)
        defer { try? fm.removeItem(at: secrets) }
        let keyFile = secrets.appendingPathComponent("k.pem"), provFile = secrets.appendingPathComponent("p.mobileprovision")
        try Data(key.utf8).write(to: keyFile, options: .completeFileProtection)
        try prov.write(to: provFile, options: .completeFileProtection)
        // Zsign takes the PEM key as "p12" with an empty password and finds the certificate inside the profile.
        guard Zsign.sign(appPath: app.path, provisionPath: provFile.path, p12Path: keyFile.path, p12Password: "",
                         customIdentifier: bundle, customName: name.trimmingCharacters(in: .whitespaces)) else {
            throw OfflineError("Signieren fehlgeschlagen (Profil abgelaufen? Unter „Gerät“ neu einrichten).")
        }
        try? fm.removeItem(at: secrets)

        status("Packen …")
        let out = work.appendingPathComponent("out.zip")
        try Zip.zipFiles(paths: [payload], zipFilePath: out, password: nil, progress: nil)
        let result = work.appendingPathComponent(title.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression) + ".ipa")
        try fm.moveItem(at: out, to: result)
        try? fm.removeItem(at: x)
        let shown = name.trimmingCharacters(in: .whitespaces)
        return Result(ipa: result, bundle: bundle, name: shown.isEmpty ? title : shown, version: version)
    }
}

// MARK: Install via local HTTPS server (itms-services), certificate from backloop.dev like Feather

final class LocalInstaller {
    static let shared = LocalInstaller()

    private struct Pack: Decodable {
        struct Info: Decodable { struct Domains: Decodable { var commonName: String }; var domains: Domains; var notAfter: String }
        var cert: String, key1: String, key2: String
        var ca: String?
        var info: Info
    }

    private static let label = "signieren-local-tls"
    private var listener: NWListener?
    private var background = UIBackgroundTaskIdentifier.invalid
    private let queue = DispatchQueue(label: "local-installer")

    /// Serves the IPA on 127.0.0.1 and opens the itms-services link. Throws a German message when that is not possible.
    func install(_ r: OfflineSigner.Result) async throws {
        stop()
        let (data, _) = try await URLSession.shared.data(from: URL(string: "https://backloop.dev/pack.json")!)
        let pack = try JSONDecoder().decode(Pack.self, from: data)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let end = f.date(from: pack.info.notAfter), end < Date() {
            throw OfflineError("Das Zertifikat von backloop.dev ist abgelaufen. Teile die IPA und öffne sie in Feather.")
        }
        let host = pack.info.domains.commonName.replacingOccurrences(of: "*", with: "local")
        let certs = Self.der(pack.cert, "CERTIFICATE") + Self.der(pack.ca ?? "", "CERTIFICATE")
        guard let leaf = certs.first, let pkcs1 = Self.der(pack.key1 + pack.key2, "PRIVATE KEY").first.flatMap(Self.pkcs1) else {
            throw OfflineError("Zertifikat von backloop.dev nicht lesbar.")
        }
        let identity = try Self.identity(cert: leaf, key: pkcs1)
        let chain = certs.dropFirst().compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        guard let sec = chain.isEmpty ? sec_identity_create(identity) : sec_identity_create_with_certificates(identity, chain as CFArray) else {
            throw OfflineError("Zertifikat konnte nicht geladen werden.")
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec)
        // Loopback only (127.0.0.1): other devices on the Wi-Fi cannot reach it; *.backloop.dev resolves to 127.0.0.1, so the TLS host still works.
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        listener = l
        let token = UUID().uuidString
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            var done = false
            l.stateUpdateHandler = { st in
                guard !done else { return }
                switch st {
                case .ready: done = true; cont.resume(returning: l.port?.rawValue ?? 0)
                case .failed(let e): done = true; cont.resume(throwing: e)
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.serve(c, r, host: host, port: l.port?.rawValue ?? 0, token: token) }
            l.start(queue: queue)
        }
        background = await MainActor.run { UIApplication.shared.beginBackgroundTask { [weak self] in self?.stop() } }
        Task { try? await Task.sleep(for: .seconds(600)); if listener === l { stop() } }
        guard let url = URL(string: "itms-services://?action=download-manifest&url=https://\(host):\(port)/\(token)/manifest.plist") else { return }
        await MainActor.run { UIApplication.shared.open(url) }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for c in [kSecClassCertificate, kSecClassKey] { SecItemDelete([kSecClass: c, kSecAttrLabel: Self.label] as CFDictionary) }
        let b = background
        background = .invalid
        if b != .invalid { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(b) } }
    }

    private static func isLoopback(_ e: NWEndpoint?) -> Bool {
        guard case .hostPort(let h, _)? = e else { return false }
        switch h {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback
        default: return false
        }
    }

    private func serve(_ c: NWConnection, _ r: OfflineSigner.Result, host: String, port: UInt16, token: String) {
        guard Self.isLoopback(c.endpoint) else { c.cancel(); return }
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
            let path = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            switch path {
            case "/\(token)/manifest.plist":
                let item: [String: Any] = [
                    "assets": [["kind": "software-package", "url": "https://\(host):\(port)/\(token)/app.ipa"]],
                    "metadata": ["bundle-identifier": r.bundle, "bundle-version": r.version, "kind": "software", "title": r.name],
                ]
                let plist = (try? PropertyListSerialization.data(fromPropertyList: ["items": [item]], format: .xml, options: 0)) ?? Data()
                Self.reply(c, 200, "text/xml", plist)
            case "/\(token)/app.ipa":
                Self.reply(c, 200, "application/octet-stream", (try? Data(contentsOf: r.ipa, options: .mappedIfSafe)) ?? Data()) { self.stop() }  // one-time
            default:
                Self.reply(c, 404, "text/plain", Data())
            }
        }
    }

    private static func reply(_ c: NWConnection, _ code: Int, _ type: String, _ body: Data, then: @escaping () -> Void = {}) {
        let head = "HTTP/1.1 \(code) OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8), contentContext: .defaultStream, isComplete: false, completion: .contentProcessed { _ in })
        c.send(content: body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel(); then() })
    }

    // PEM helpers: every block of one type as DER
    private static func der(_ pem: String, _ type: String) -> [Data] {
        var out = [Data](), cur: String?
        for line in pem.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("-----BEGIN \(type)") { cur = "" }
            else if line.hasPrefix("-----END \(type)") { if let c = cur, let d = Data(base64Encoded: c) { out.append(d) }; cur = nil }
            else if cur != nil { cur! += line.trimmingCharacters(in: .whitespaces) }
        }
        return out
    }

    /// RSA key inside a PKCS#8 wrapper: SEQUENCE { INTEGER, SEQUENCE { algorithm }, OCTET STRING { PKCS#1 } }
    private static func pkcs1(_ d: Data) -> Data? {
        let b = [UInt8](d)
        var i = 0
        func length() -> Int? {
            guard i < b.count else { return nil }
            var l = Int(b[i]); i += 1
            if l & 0x80 != 0 {
                let n = l & 0x7f
                guard n <= 4, i + n <= b.count else { return nil }
                l = 0
                for _ in 0..<n { l = l << 8 | Int(b[i]); i += 1 }
            }
            return l
        }
        func enter(_ tag: UInt8) -> Int? {
            guard i < b.count, b[i] == tag else { return nil }
            i += 1
            return length()
        }
        guard enter(0x30) != nil, let v = enter(0x02) else { return nil }
        i += v
        guard let alg = enter(0x30) else { return nil }
        i += alg
        guard let n = enter(0x04), i + n <= b.count else { return nil }
        return Data(b[i..<i + n])
    }

    /// Certificate and key go into the app's own keychain just long enough to get a SecIdentity (removed in stop()).
    private static func identity(cert: Data, key: Data) throws -> SecIdentity {
        for c in [kSecClassCertificate, kSecClassKey] { SecItemDelete([kSecClass: c, kSecAttrLabel: label] as CFDictionary) }
        var err: Unmanaged<CFError>?
        guard let c = SecCertificateCreateWithData(nil, cert as CFData),
              let k = SecKeyCreateWithData(key as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, &err) else {
            throw OfflineError("Zertifikat von backloop.dev nicht lesbar.")
        }
        let ok = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: c, kSecAttrLabel: label] as CFDictionary, nil) == errSecSuccess
            && SecItemAdd([kSecClass: kSecClassKey, kSecValueRef: k, kSecAttrLabel: label, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as CFDictionary, nil) == errSecSuccess
        var out: CFTypeRef?
        guard ok, SecItemCopyMatching([kSecClass: kSecClassIdentity, kSecAttrLabel: label, kSecReturnRef: true] as CFDictionary, &out) == errSecSuccess, let id = out else {
            throw OfflineError("Zertifikat konnte nicht geladen werden.")
        }
        return id as! SecIdentity
    }
}

// MARK: UI

struct OfflineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("offlinePPQOn") private var ppq = true
    @State private var pick = false
    @State private var file: URL?
    @State private var name = ""
    @State private var chosen: Set<String> = []
    @State private var tweaks = OfflineTweaks.installed()
    @State private var status = ""
    @State private var error: String?
    @State private var busy = false
    @State private var result: OfflineSigner.Result?

    var body: some View {
        NavigationStack {
            List {
                if OfflineKit.expires == nil {
                    Text("Erst unter „Gerät“ → „Offline signieren“ einrichten (dafür muss der Server erreichbar sein).").foregroundStyle(.secondary)
                }
                Section {
                    Button(file?.lastPathComponent ?? "IPA auswählen", systemImage: "doc") { pick = true }
                    TextField("Name (optional)", text: $name)
                    Toggle("PPQ-Schutz (Bundle-ID tarnen)", isOn: $ppq)
                } footer: { Text("Mit Schutz installiert sich die App als eigene App neben einer gleichen vom Server.") }
                if !tweaks.isEmpty {
                    Section("Tweaks") {
                        ForEach(tweaks) { t in
                            Toggle(t.name, isOn: Binding(get: { chosen.contains(t.id) }, set: { if $0 { chosen.insert(t.id) } else { chosen.remove(t.id) } }))
                        }
                    }
                }
                Section {
                    Button("Signieren & installieren") { go() }.disabled(file == nil || busy || OfflineKit.expires == nil)
                    if busy { ProgressView() }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                if let r = result {
                    Section {
                        ShareLink("IPA teilen (z. B. für Feather)", item: r.ipa)
                    } footer: { Text("Falls die Installation nicht startet: IPA teilen und in Feather öffnen oder sichern.") }
                }
            }
            .navigationTitle("Offline signieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
            .fileImporter(isPresented: $pick, allowedContentTypes: [.data]) { r in
                if case .success(let u) = r { file = u }
            }
        }
    }

    private func go() {
        guard let file else { return }
        busy = true; error = nil; result = nil
        Task {
            do {
                let r = try await OfflineSigner.sign(ipa: file, name: name, ppq: ppq, tweaks: Array(chosen)) { s in Task { @MainActor in status = s } }
                result = r
                status = "Installation wird gestartet …"
                try await LocalInstaller.shared.install(r)
                status = "Installation gestartet – bestätige sie auf dem Home-Bildschirm."
            } catch {
                self.error = error.localizedDescription
                status = ""
            }
            busy = false
        }
    }
}

struct OfflineSection: View {
    @ObservedObject var model: Model
    @State private var expires = OfflineKit.expires
    @State private var show = false
    @State private var busy = false

    var body: some View {
        Section {
            if let e = expires { Text("Eingerichtet, Profil gilt bis \(e)").foregroundStyle(.green) }
            Button(busy ? "…" : "Einrichten / Aktualisieren") {
                busy = true
                Task {
                    do { try await OfflineKit.fetch(); expires = OfflineKit.expires; model.msg = "Offline-Signieren eingerichtet" }
                    catch { model.msg = (error as? OfflineError)?.errorDescription ?? "Server nicht erreichbar. Ist Tailscale an?" }
                    busy = false
                }
            }.disabled(busy)
            Button("Tweaks für offline laden") {
                busy = true
                Task {
                    do { model.msg = "\(try await OfflineTweaks.download()) Tweaks geladen" }
                    catch { model.msg = "Tweaks konnten nicht geladen werden." }
                    busy = false
                }
            }.disabled(busy)
            Button("Offline signieren") { show = true }
            if expires != nil {
                Button("Entfernen", role: .destructive) { OfflineKit.remove(); expires = nil }
            }
        } header: { Text("Offline signieren") } footer: {
            Text("Signiert eine IPA direkt auf dem iPhone, wenn der Server nicht erreichbar ist. Schlüssel und Profil liegen nur im Schlüsselbund dieses Geräts.")
        }
        .sheet(isPresented: $show) { OfflineSheet() }
    }
}
