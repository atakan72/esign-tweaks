import CryptoKit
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
    struct TLS: Decodable { var host, cert, key: String }
    struct Kit: Decodable { var key, cert, profile, expires: String; var tls: TLS? }

    private static let names = ["key", "cert", "profile", "expires", "tls_host", "tls_cert", "tls_key"]

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "offline-kit",
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
    }

    static func save(_ k: Kit) throws {
        var items = [("key", k.key), ("cert", k.cert), ("profile", k.profile), ("expires", k.expires)]
        if let t = k.tls { items += [("tls_host", t.host), ("tls_cert", t.cert), ("tls_key", t.key)] }
        else { ["tls_host", "tls_cert", "tls_key"].forEach { SecItemDelete(query($0) as CFDictionary) } }
        for (n, v) in items {
            SecItemDelete(query(n) as CFDictionary)
            var q = query(n)
            q[kSecValueData as String] = Data(v.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else {
                remove()
                throw OfflineError("Schlüsselbund: Speichern fehlgeschlagen.")
            }
        }
        expires = k.expires
    }

    static func load(_ name: String) -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func remove() { names.forEach { SecItemDelete(query($0) as CFDictionary) }; OfflineLibrary.remove(); expires = nil }

    private(set) static var expires: String? = OfflineKit.load("expires")  // cached: bodies must not read the Keychain

    static func tlsLeaf() -> Data? { load("tls_cert").flatMap { OfflineTLS.blocks($0, "CERTIFICATE").first } }
    /// When the local-install certificate ends; nil when the kit has none.
    static var tlsExpiry: Date? { tlsLeaf().flatMap(OfflineTLS.notAfter) }
    static var tlsValid: Bool { (tlsExpiry ?? .distantPast) > Date() }

    /// Pairing token (from the QR code at the server): own Keychain item, never shown, never logged.
    private static func put(_ n: String, _ v: String) -> Bool {
        SecItemDelete(query(n) as CFDictionary)
        var q = query(n)
        q[kSecValueData as String] = Data(v.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    /// Format check only: a token is stored once a kit fetch with it has worked.
    static func validToken(_ token: String) -> Bool {
        (16...64).contains(token.count) && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static let unpaired = "Nicht gekoppelt – am Surface 127.0.0.1:8790/pair öffnen und mit der Kamera scannen"
    /// Shown in the Gerät section after a 401 (also from the silent refresh); cleared by the next success.
    private(set) static var pairLine: String?

    /// GET /api/offline-kit and store it.
    /// `trying`: a new pairing token, tested first; the stored one stays until the test works.
    static func fetch(trying: String? = nil) async throws {
        let token = trying ?? load("pair")
        let (code, d) = try await Server.send("GET", "/api/offline-kit", headers: token.map { ["X-Kit-Token": $0] } ?? [:])
        if code == 401, trying != nil { throw OfflineError("Code ungültig") }
        if code == 401 {
            struct E: Decodable { var error: String?; var msg: String? }
            let e = try? JSONDecoder().decode(E.self, from: d)
            if token != nil { SecItemDelete(query("pair") as CFDictionary) }  // 401 after a pairing: the server rotated it
            pairLine = e?.msg ?? unpaired
            throw OfflineError(pairLine ?? unpaired)
        }
        if let e = Server.failure(code, d) { throw OfflineError(e) }
        pairLine = nil
        try save(try JSONDecoder().decode(Kit.self, from: d))
        if let t = trying { _ = put("pair", t) }
        struct Box: Decodable { var library: OfflineLibrary? }
        if let lib = (try? JSONDecoder().decode(Box.self, from: d))?.library { OfflineLibrary.save(lib) }
    }

    private static var lastRefresh = Date.distantPast
    /// Silent refresh on a successful server contact (at most every 30 minutes), only when the kit was set up before.
    static func refreshSilently() async {
        guard expires != nil, Date().timeIntervalSince(lastRefresh) > 1800 else { return }
        lastRefresh = Date()
        try? await fetch()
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

// MARK: Crash breadcrumb

/// The phase of the running offline action is written before each step; if the next launch still finds one, the last run died there.
enum Crumb {
    private static let key = "offlinePhase"
    private(set) static var lastCrash: String?

    static func set(_ phase: String) {
        UserDefaults.standard.set(phase, forKey: key)
        UserDefaults.standard.synchronize()  // flushed now: the next step may be the crash
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key); UserDefaults.standard.synchronize() }

    /// Once at launch: what the previous run left behind.
    static func captureLaunch() {
        lastCrash = UserDefaults.standard.string(forKey: key)
        clear()
    }
}

// MARK: Signing

/// Option dict as the server stores it (GET /api/offline-kit -> library.apps[].opts).
struct OfflineOpts: Codable {
    var docs, minver, rm_ext, rm_uisd, rm_watch, inject_ext, promotion, gamemode, noglass, rm_schemes, ppq, jit, boost: Bool?
    var name, style: String?
}

struct OfflinePlan {
    var bundle: String?  // nil: a new app, the ID is derived from the original one
    var expectedOrig: String?  // the bundle the source declared; the IPA must carry the same one
    var ppq: String?  // suffix for a derived ID
    var opts = OfflineOpts()
    var dylibs: [(name: String, data: Data)] = []
    var icon: Data?
}

enum OfflineSigner {
    /// The profile's Entitlements with keychain-access-groups replaced by [TEAMID.targetBundle].
    static func isolatedEntitlements(profile: Data, bundle: String) throws -> Data {
        guard let s = profile.range(of: Data("<?xml".utf8)), let e = profile.range(of: Data("</plist>".utf8)), s.lowerBound < e.upperBound,
              let plist = try PropertyListSerialization.propertyList(from: profile[s.lowerBound..<e.upperBound], format: nil) as? [String: Any],
              var ents = plist["Entitlements"] as? [String: Any], let team = (plist["TeamIdentifier"] as? [String])?.first else {
            throw OfflineError("Profil nicht lesbar – unter „Gerät“ neu einrichten.")
        }
        ents["keychain-access-groups"] = [team + "." + bundle]
        return try PropertyListSerialization.data(fromPropertyList: ents, format: .xml, options: 0)
    }

    private static let zipReady: Void = Zip.addCustomFileExtension("ipa")
    struct Result { var ipa: URL; var bundle: String; var name: String; var version: String; var orig: String }

    /// New apps: com.atakan. + original ID (+ PPQ suffix), same rule as the server. Foreign IDs under our prefix are refused.
    static func newBundleID(_ orig: String, ppq: String?) throws -> String {
        guard !orig.lowercased().hasPrefix("com.atakan.") else { throw OfflineError("Bundle-ID der App beginnt mit com.atakan. – abgelehnt.") }
        let base = "com.atakan." + orig.replacingOccurrences(of: "[^A-Za-z0-9.-]", with: "-", options: .regularExpression)
        try checkReserved(base)
        return ppq.map { base + "." + $0 } ?? base
    }

    /// Same as lib.add_ipa: never the Signieren app itself (its Keychain holds the signing key) or a boost slot.
    static func checkReserved(_ bundle: String, allowBoost: Bool = false) throws {
        let low = bundle.lowercased()
        if low.hasPrefix("com.atakan.signieren") || (!allowBoost && low.hasPrefix("com.atakan.boost")) { throw OfflineError("Bundle-ID ist reserviert – abgelehnt.") }
    }

    /// Bundle ID a new app from a source would get (for display).
    static func preview(_ orig: String, ppq: Bool) -> String {
        "com.atakan." + orig.replacingOccurrences(of: "[^A-Za-z0-9.-]", with: "-", options: .regularExpression) + (ppq ? ".xxxxxx" : "")
    }

    static func randomPPQ() -> String { String((0..<6).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! }) }

    static func sign(ipa: URL, plan: OfflinePlan, status: @escaping (String) -> Void) async throws -> Result {
        try await Task.detached { try run(ipa, plan, status) }.value
    }

    private static func plist(_ url: URL, _ change: (inout [String: Any]) -> Void) throws {
        var fmt = PropertyListSerialization.PropertyListFormat.binary
        guard var p = try PropertyListSerialization.propertyList(from: try Data(contentsOf: url), options: .mutableContainers, format: &fmt) as? [String: Any] else {
            throw OfflineError("Info.plist der App nicht lesbar.")
        }
        change(&p)
        try PropertyListSerialization.data(fromPropertyList: p, format: fmt, options: 0).write(to: url)
    }

    private static func safeName(_ s: String) -> String? {
        let n = (s as NSString).lastPathComponent
        return n.range(of: "^[A-Za-z0-9._ -]+$", options: .regularExpression) != nil && n != ".." ? n : nil
    }

    /// The custom name in every language: zsign only sets Info.plist, but localized InfoPlist.strings would win.
    private static func localize(_ app: URL, _ name: String) {
        let fm = FileManager.default
        for dir in (try? fm.contentsOfDirectory(atPath: app.path)) ?? [] where dir.hasSuffix(".lproj") {
            let f = app.appendingPathComponent(dir).appendingPathComponent("InfoPlist.strings")
            guard let data = try? Data(contentsOf: f) else { continue }
            var fmt = PropertyListSerialization.PropertyListFormat.binary
            if var p = (try? PropertyListSerialization.propertyList(from: data, options: .mutableContainers, format: &fmt)) as? [String: Any] {
                let keys = ["CFBundleDisplayName", "CFBundleName"].filter { p[$0] != nil }
                guard !keys.isEmpty else { continue }
                keys.forEach { p[$0] = name }
                if let out = try? PropertyListSerialization.data(fromPropertyList: p, format: .binary, options: 0) { try? out.write(to: f) }
                continue
            }
            let utf16 = data.prefix(2) == Data([0xff, 0xfe]) || data.prefix(2) == Data([0xfe, 0xff])
            guard let t = String(data: data, encoding: utf16 ? .utf16 : .utf8),
                  let re = try? NSRegularExpression(pattern: #"("?CFBundle(?:Display)?Name"?\s*=\s*)"(?:[^"\\]|\\.)*""#) else { continue }
            let q = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let n = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "$1\"" + NSRegularExpression.escapedTemplate(for: q) + "\"")
            if n != t, let out = n.data(using: utf16 ? .utf16 : .utf8) { try? out.write(to: f) }
        }
    }

    private static func run(_ ipa: URL, _ plan: OfflinePlan, _ status: (String) -> Void) throws -> Result {
        let fm = FileManager.default
        let o = plan.opts
        guard let key = OfflineKit.load("key"), let prov = OfflineKit.load("profile").flatMap({ Data(base64Encoded: $0) }) else {
            throw OfflineError("Offline-Signieren nicht eingerichtet (Gerät → Offline signieren → Einrichten).")
        }
        let tmp = fm.temporaryDirectory
        for old in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where old.hasPrefix("offline-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(old))
        }
        let work = tmp.appendingPathComponent("offline-" + UUID().uuidString)
        let prot: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: prot)

        status("Entpacken …")
        Crumb.set("Prüfen der IPA")
        let scoped = ipa.startAccessingSecurityScopedResource()
        defer { if scoped { ipa.stopAccessingSecurityScopedResource() } }
        try ZipGuard.check(ipa)
        Crumb.set("Entpacken")
        _ = zipReady
        let x = work.appendingPathComponent("x")
        if ipa.pathExtension == "ipa" || ipa.pathExtension == "zip" {
            try Zip.unzipFile(ipa, destination: x, overwrite: true, password: nil)  // straight from the file, no copy
        } else {
            let zip = work.appendingPathComponent("in.zip")  // Zip only takes known extensions
            try fm.copyItem(at: ipa, to: zip)
            try Zip.unzipFile(zip, destination: x, overwrite: true, password: nil)
            try? fm.removeItem(at: zip)
        }
        // nothing may be a symlink or sit outside the work dir
        let root = x.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        for case let u as URL in fm.enumerator(at: x, includingPropertiesForKeys: [.isSymbolicLinkKey])! {
            if (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true || !(u.standardizedFileURL.resolvingSymlinksInPath().path + "/").hasPrefix(root) {
                throw OfflineError("Die IPA enthält Verknüpfungen oder unzulässige Pfade – abgelehnt.")
            }
        }
        let payload = x.appendingPathComponent("Payload")
        guard let appName = try fm.contentsOfDirectory(atPath: payload.path).first(where: { $0.hasSuffix(".app") }) else {
            throw OfflineError("Keine App in der IPA gefunden.")
        }
        let app = payload.appendingPathComponent(appName)
        let infoURL = app.appendingPathComponent("Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL), let orig = info["CFBundleIdentifier"] as? String,
              let exe = (info["CFBundleExecutable"] as? String).flatMap(safeName) else {
            throw OfflineError("Info.plist der App nicht lesbar.")
        }
        let title = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appName
        let version = (info["CFBundleShortVersionString"] as? String) ?? "1"
        if let ex = plan.expectedOrig, ex != orig { throw OfflineError("Die IPA passt nicht zur Quelle (andere Bundle-ID) – abgelehnt.") }
        let bundle = try plan.bundle ?? newBundleID(orig, ppq: plan.ppq)
        try checkReserved(bundle, allowBoost: plan.bundle != nil)  // library re-signs may use a boost slot, never the Signieren ID
        let name = (o.name ?? "").trimmingCharacters(in: .whitespaces)

        status("Optionen anwenden …")
        Crumb.set("Optionen anwenden")
        let faceID = plan.dylibs.contains { $0.name == "applock.dylib" }
        try plist(infoURL) { p in
            if o.promotion == true { p["CADisableMinimumFrameDurationOnPhone"] = true }
            if o.gamemode == true { p["GCSupportsGameMode"] = true }
            if let s = o.style, s == "Light" || s == "Dark" { p["UIUserInterfaceStyle"] = s }
            if o.noglass == true { p["UIDesignRequiresCompatibility"] = true }
            if o.rm_schemes == true { p["CFBundleURLTypes"] = nil }
            if o.docs == true { p["UIFileSharingEnabled"] = true; p["LSSupportsOpeningDocumentsInPlace"] = true }
            if o.minver == true { p["MinimumOSVersion"] = "12.0" }
            if o.rm_uisd == true { p["UISupportedDevices"] = nil }
            if faceID { p["NSFaceIDUsageDescription"] = "Zum Entsperren der App" }
            if plan.icon != nil {
                p["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["ESIcon60x60"]]]
                p["CFBundleIconName"] = nil
            }
        }
        if !name.isEmpty { localize(app, name) }
        if o.rm_ext == true { try? fm.removeItem(at: app.appendingPathComponent("PlugIns")) }
        if o.rm_watch == true { try? fm.removeItem(at: app.appendingPathComponent("Watch")) }
        if let icon = plan.icon, let img = UIImage(data: icon) {
            for (px, suffix) in [(120, "@2x"), (180, "@3x")] {
                let f = UIGraphicsImageRendererFormat(); f.scale = 1
                let png = UIGraphicsImageRenderer(size: CGSize(width: px, height: px), format: f).pngData { _ in img.draw(in: CGRect(x: 0, y: 0, width: px, height: px)) }
                try png.write(to: app.appendingPathComponent("ESIcon60x60\(suffix).png"))
            }
        }

        let names = plan.dylibs.compactMap { d in safeName(d.name).flatMap { $0.hasSuffix(".dylib") ? ($0, d.data) : nil } }
        if !names.isEmpty {
            status("Tweaks einfügen …")
            Crumb.set("Tweaks einfügen")
            let frameworks = app.appendingPathComponent("Frameworks")
            try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
            var targets = [(app.appendingPathComponent(exe), "@executable_path/Frameworks/")]
            if o.inject_ext == true, let appex = try? fm.contentsOfDirectory(atPath: app.appendingPathComponent("PlugIns").path) {
                for e in appex where e.hasSuffix(".appex") {
                    let dir = app.appendingPathComponent("PlugIns").appendingPathComponent(e)
                    if let x = NSDictionary(contentsOf: dir.appendingPathComponent("Info.plist"))?["CFBundleExecutable"] as? String, let n = safeName(x) {
                        targets.append((dir.appendingPathComponent(n), "@executable_path/../../Frameworks/"))
                    }
                }
            }
            for (n, data) in names {
                try data.write(to: frameworks.appendingPathComponent(n))
                for (exePath, prefix) in targets {
                    guard Zsign.injectDyLib(appExecutable: exePath.path, with: prefix + n, weak: false) else {
                        throw OfflineError("Tweak „\(n)“ ließ sich nicht einfügen.")
                    }
                }
            }
        }

        status("Signieren …")
        Crumb.set("Signieren (Zsign)")
        let secrets = tmp.appendingPathComponent("offline-" + UUID().uuidString)  // swept like the work dirs if we are killed
        try fm.createDirectory(at: secrets, withIntermediateDirectories: true, attributes: prot)
        defer { try? fm.removeItem(at: secrets) }
        let keyFile = secrets.appendingPathComponent("k.pem"), provFile = secrets.appendingPathComponent("p.mobileprovision")
        try Data(key.utf8).write(to: keyFile, options: .completeFileProtection)
        try prov.write(to: provFile, options: .completeFileProtection)
        // The Zsign package takes one profile, so everything uses the wildcard profile (the server's own fallback for
        // apps whose nested bundles have no explicit profile). Zsign renames extensions by the main ID's prefix.
        // The PEM key goes in as "p12" with an empty password; the certificate comes from the profile.
        // Keychain isolation: the wildcard profile would give the app (and its extensions) keychain-access-groups TEAM.*, i.e. access to the Keychain
        // of every Signieren build. Zsign takes one entitlements file for the app and all nested bundles, so they share the one group TEAM.<bundle>.
        var entPath = ""
        if !bundle.lowercased().hasPrefix("com.atakan.signieren") {
            let entFile = secrets.appendingPathComponent("e.plist")
            try isolatedEntitlements(profile: prov, bundle: bundle).write(to: entFile, options: .completeFileProtection)
            entPath = entFile.path
        }
        guard Zsign.sign(appPath: app.path, provisionPath: provFile.path, p12Path: keyFile.path, p12Password: "", entitlementsPath: entPath,
                         customIdentifier: bundle, customName: name, completion: { _ in }) else {  // zsign.mm calls the block unconditionally: nil = crash
            throw OfflineError("Signieren fehlgeschlagen (Profil abgelaufen? Unter „Gerät“ neu einrichten).")
        }
        try? fm.removeItem(at: secrets)

        status("Packen …")
        Crumb.set("Packen")
        let out = work.appendingPathComponent("out.zip")
        try Zip.zipFiles(paths: [payload], zipFilePath: out, password: nil, compression: .BestSpeed, progress: nil)
        let result = work.appendingPathComponent(title.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression) + ".ipa")
        try fm.moveItem(at: out, to: result)
        try? fm.removeItem(at: x)
        return Result(ipa: result, bundle: bundle, name: name.isEmpty ? title : name, version: version, orig: orig)
    }
}

/// Checks the zip's central directory before anything is extracted: no absolute or ".." names, no symlinks,
/// bounded entry count and unpacked size (zip-slip and zip-bomb protection).
enum ZipGuard {
    static let maxUnpacked: UInt64 = 8 << 30

    static func check(_ url: URL) throws {
        let bad = OfflineError("Die Datei ist keine gültige IPA.")
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let size = try h.seekToEnd()
        let tail = min(size, 70_000)
        try h.seek(toOffset: size - tail)
        let t = [UInt8](try h.read(upToCount: Int(tail)) ?? Data())
        func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ b: [UInt8], _ i: Int) -> UInt64 { UInt64(b[i]) | UInt64(b[i + 1]) << 8 | UInt64(b[i + 2]) << 16 | UInt64(b[i + 3]) << 24 }
        guard t.count >= 22, let e = (0...(t.count - 22)).reversed().first(where: { u32(t, $0) == 0x06054b50 }) else { throw bad }
        let count = u16(t, e + 10), cdSize = u32(t, e + 12), cdOff = u32(t, e + 16)
        guard count != 0xFFFF, cdOff != 0xFFFF_FFFF, cdSize < (64 << 20), cdOff + cdSize <= size else { throw OfflineError("IPA zu groß oder nicht unterstützt (Zip64).") }
        try h.seek(toOffset: cdOff)
        let cd = [UInt8](try h.read(upToCount: Int(cdSize)) ?? Data())
        var i = 0, total: UInt64 = 0
        for _ in 0..<count {
            guard i + 46 <= cd.count, u32(cd, i) == 0x02014b50 else { throw bad }
            let nameLen = u16(cd, i + 28), extra = u16(cd, i + 30), comment = u16(cd, i + 32)
            guard i + 46 + nameLen <= cd.count else { throw bad }
            total += u32(cd, i + 24)
            let name = String(decoding: cd[(i + 46)..<(i + 46 + nameLen)], as: UTF8.self)
            let unix = (u32(cd, i + 38) >> 16) & 0xF000  // S_IFLNK check on the external attributes, whatever the host byte says
            if name.hasPrefix("/") || name.contains("\\") || name.split(separator: "/").contains("..") || unix == 0xA000 || total > maxUnpacked {
                throw OfflineError("Die IPA enthält unzulässige Pfade oder ist zu groß – abgelehnt.")
            }
            i += 46 + nameLen + extra + comment
        }
    }
}

// MARK: Install via local HTTPS server (itms-services); certificate + host come from the offline kit

final class LocalInstaller {
    static let shared = LocalInstaller()

    private var listener: NWListener?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var observer: NSObjectProtocol?
    private var events = [String]()
    private let lock = NSLock()

    /// In-memory trace (no persistence): the last entries go into the error text when the self-test fails.
    private func log(_ s: String) { lock.lock(); events.append(s); lock.unlock() }
    private func trail() -> String { lock.lock(); defer { lock.unlock() }; return "Server: " + events.suffix(8).joined(separator: " | ") }
    private let queue = DispatchQueue(label: "local-installer")

    /// Serves the IPA on 127.0.0.1 and opens the itms-services link. Throws a German message when that is not possible.
    func install(_ r: OfflineSigner.Result) async throws {
        stop()
        lock.lock(); events = []; lock.unlock()
        guard let host = OfflineKit.load("tls_host"), let leaf = OfflineKit.tlsLeaf(), OfflineKit.tlsValid,
              let pem = OfflineKit.load("tls_cert"), let key = OfflineKit.load("tls_key").flatMap(OfflineTLS.secKey) else {
            throw OfflineError("Offline-Installieren ist nicht eingerichtet oder abgelaufen. Teile die IPA und öffne sie in Feather.")
        }
        Crumb.set("Installer: Zertifikat")
        let identity = try OfflineTLS.identity(cert: leaf, key: key)
        let chain = OfflineTLS.blocks(pem, "CERTIFICATE").dropFirst().compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        guard let sec = chain.isEmpty ? sec_identity_create(identity) : sec_identity_create_with_certificates(identity, chain as CFArray) else {
            throw OfflineError("Zertifikat konnte nicht geladen werden.")
        }
        Crumb.set("Installer: Listener")
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec)
        // Loopback only (127.0.0.1): other devices on the Wi-Fi cannot reach it; the kit host resolves to 127.0.0.1, so the TLS host still works.
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        listener = l
        let token = UUID().uuidString
        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            var done = false
            l.stateUpdateHandler = { [weak self] st in
                self?.log("Listener \(st)")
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
        await MainActor.run { keepAlive() }
        Task { try? await Task.sleep(for: .seconds(600)); if listener === l { stop() } }
        log("bereit :\(port)")
        do { try await selfCheck(host: host, port: port, token: token) } catch { stop(); throw error }
        Crumb.set("Installer: itms-services öffnen")
        guard let url = URL(string: "itms-services://?action=download-manifest&url=https://\(host):\(port)/\(token)/manifest.plist") else { return }
        await MainActor.run { UIApplication.shared.open(url) }
    }

    /// iOS suspends the app while the install prompt is up. A background task keeps the listener alive; when it runs out, ask for a new one
    /// (and again when the app goes to the background) as long as the listener lives. The system can still refuse: then the share sheet is the way.
    @MainActor private func keepAlive() {
        let old = background
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            guard let self, self.listener != nil else { return }
            Task { @MainActor in self.keepAlive() }
        }
        if old != .invalid { UIApplication.shared.endBackgroundTask(old) }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                if self?.listener != nil { self?.keepAlive() }
            }
        }
    }

    /// Before iOS is asked: the host must resolve to loopback (routers with DNS-rebind protection drop that answer) and the manifest must load over HTTPS.
    private func selfCheck(host: String, port: UInt16, token: String) async throws {
        Crumb.set("Installer: DNS-Auflösung")
        let loop = await Task.detached { () -> Bool in
            var res: UnsafeMutablePointer<addrinfo>?
            var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
            guard getaddrinfo(host, nil, &hints, &res) == 0 else { return false }
            defer { freeaddrinfo(res) }
            var p = res
            while let a = p {
                if a.pointee.ai_family == AF_INET {
                    let ip = a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                    if ip == 0x7f00_0001 { return true }
                } else if a.pointee.ai_family == AF_INET6 {
                    let v6 = a.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                    if withUnsafeBytes(of: v6, { $0.dropLast().allSatisfy { $0 == 0 } && $0.last == 1 }) { return true }
                }
                p = a.pointee.ai_next
            }
            return false
        }.value
        guard loop else {
            throw OfflineError("Dein Netzwerk blockiert \(host) (DNS-Rebind-Schutz im Router). Lösung: im Router eine Ausnahme für \(host) eintragen (FRITZ!Box: Heimnetz → Netzwerk → Netzwerkeinstellungen → DNS-Rebind-Schutz), oder kurz mobile Daten nutzen. Die IPA kannst du teilen.")
        }
        Crumb.set("Installer: Selbsttest HTTPS")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.connectionProxyDictionary = [:]
        guard let u = URL(string: "https://\(host):\(port)/\(token)/manifest.plist") else { return }
        do {
            let (_, resp) = try await URLSession(configuration: cfg).data(from: u)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw OfflineError("Lokaler Installer-Selbsttest: HTTP \(code) statt 200. Die IPA kannst du teilen. \(trail())") }
        } catch let e as URLError {
            let tlsCodes: [URLError.Code] = [.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected]
            throw OfflineError(tlsCodes.contains(e.code)
                ? "Lokaler Installer-Selbsttest: TLS fehlgeschlagen (\(e.localizedDescription)). Kit unter Gerät aktualisieren; die IPA kannst du teilen. \(trail())"
                : "Lokaler Installer-Selbsttest: Verbindung zu \(host) fehlgeschlagen (\(e.localizedDescription)). Die IPA kannst du teilen. \(trail())")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        OfflineTLS.clean()
        let b = background
        background = .invalid
        if b != .invalid { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(b) } }
    }

    private static func isLoopback(_ e: NWEndpoint?) -> Bool {
        guard case .hostPort(let h, _)? = e else { return false }
        switch h {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || (a.isIPv4Mapped && a.asIPv4?.isLoopback == true)  // ::ffff:127.0.0.1
        default: return false
        }
    }

    private func serve(_ c: NWConnection, _ r: OfflineSigner.Result, host: String, port: UInt16, token: String) {
        log("conn \(c.endpoint)")
        c.stateUpdateHandler = { [weak self] st in self?.log("conn \(st)") }
        c.start(queue: queue)  // also for a rejected one: the client then gets a close instead of hanging
        guard Self.isLoopback(c.endpoint) else { log("abgelehnt \(c.endpoint)"); c.cancel(); return }
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, err in
            let path = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            self?.log("empfangen \(data?.count ?? 0) B \(path.isEmpty ? "ohne Pfad" : "Pfad ok")\(err.map { " Fehler \($0)" } ?? "")")
            switch path {
            case "/\(token)/manifest.plist":
                let item: [String: Any] = [
                    "assets": [["kind": "software-package", "url": "https://\(host):\(port)/\(token)/app.ipa"]],
                    "metadata": ["bundle-identifier": r.bundle, "bundle-version": r.version, "kind": "software", "title": r.name],
                ]
                let plist = (try? PropertyListSerialization.data(fromPropertyList: ["items": [item]], format: .xml, options: 0)) ?? Data()
                self?.reply(c, 200, "text/xml", plist)
            case "/\(token)/app.ipa":
                self?.sendFile(c, r.ipa) { self?.stop() }  // one-time
            default:
                self?.reply(c, 404, "text/plain", Data())
            }
        }
    }

    private func head(_ code: Int, _ type: String, _ length: Int) -> Data {
        let reason = code == 200 ? "OK" : "Not Found"
        return Data("HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n".utf8)
    }

    /// Closes after a grace period so the peer can read everything; never an immediate cancel.
    private func finish(_ c: NWConnection, then: @escaping () -> Void = {}) {
        queue.asyncAfter(deadline: .now() + 2) { c.cancel(); then() }
    }

    /// Header and body as ONE send.
    private func reply(_ c: NWConnection, _ code: Int, _ type: String, _ body: Data) {
        c.send(content: head(code, type, body.count) + body, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { [weak self] err in
            self?.log(err.map { "Sendefehler: \($0)" } ?? "gesendet \(code) \(body.count) B")
            self?.finish(c)
        })
    }

    /// The IPA from the file in 256 KB chunks, each send waits for the previous one.
    private func sendFile(_ c: NWConnection, _ url: URL, then: @escaping () -> Void) {
        guard let h = try? FileHandle(forReadingFrom: url), let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int else {
            reply(c, 404, "text/plain", Data()); return
        }
        var sent = 0
        func next(_ first: Data) {
            let chunk = (try? h.read(upToCount: 256 << 10)) ?? Data()
            let data = first + chunk
            let last = chunk.isEmpty
            c.send(content: data.isEmpty ? nil : data, contentContext: .defaultMessage, isComplete: last, completion: .contentProcessed { [weak self] err in
                sent += chunk.count
                if let err { self?.log("IPA Sendefehler: \(err)"); try? h.close(); c.cancel(); return }
                if last { self?.log("IPA gesendet \(sent) B"); try? h.close(); self?.finish(c, then: then) } else { next(Data()) }
            })
        }
        next(head(200, "application/octet-stream", size))
    }

}

// MARK: TLS material of the local install server (PEM parsing, expiry, identity)

enum OfflineTLS {
    /// Every PEM block of one type as DER.
    static func blocks(_ pem: String, _ type: String) -> [Data] {
        var out = [Data](), cur: String?
        for line in pem.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("-----BEGIN \(type)-----") { cur = "" }
            else if line.hasPrefix("-----END \(type)-----") { if let c = cur, let d = Data(base64Encoded: c) { out.append(d) }; cur = nil }
            else if cur != nil { cur! += line.trimmingCharacters(in: .whitespaces) }
        }
        return out
    }

    /// Minimal DER walker.
    private struct DER {
        let b: [UInt8]
        var i = 0
        init(_ d: Data) { b = [UInt8](d) }
        mutating func length() -> Int? {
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
        /// Steps into an element with this tag and returns its length.
        mutating func enter(_ tag: UInt8) -> Int? {
            guard i < b.count, b[i] == tag else { return nil }
            i += 1
            return length()
        }
        /// Skips a whole element with this tag.
        mutating func skip(_ tag: UInt8) -> Bool {
            guard let n = enter(tag), i + n <= b.count else { return false }
            i += n
            return true
        }
        mutating func content(_ tag: UInt8) -> Data? {
            guard let n = enter(tag), i + n <= b.count else { return nil }
            defer { i += n }
            return Data(b[i..<i + n])
        }
    }

    /// notAfter of a certificate: Certificate { TBS { [0] version, serial, sigAlg, issuer, Validity { notBefore, notAfter } } }
    static func notAfter(_ cert: Data) -> Date? {
        var d = DER(cert)
        guard d.enter(0x30) != nil, d.enter(0x30) != nil else { return nil }
        if d.i < d.b.count, d.b[d.i] == 0xA0 { guard d.skip(0xA0) else { return nil } }
        guard d.skip(0x02), d.skip(0x30), d.skip(0x30), d.enter(0x30) != nil, d.skip(0x17) || d.skip(0x18) else { return nil }
        // the skip above consumed notBefore (UTCTime or GeneralizedTime); now read notAfter
        let tag = d.i < d.b.count ? d.b[d.i] : 0
        guard tag == 0x17 || tag == 0x18, let s = d.content(tag).flatMap({ String(data: $0, encoding: .ascii) }) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = tag == 0x17 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
        return f.date(from: s)
    }

    /// Private key from PEM: "EC PRIVATE KEY" (SEC1) or "PRIVATE KEY" (PKCS#8, EC or RSA) or "RSA PRIVATE KEY" (PKCS#1).
    static func secKey(_ pem: String) -> SecKey? {
        func make(_ d: Data, _ type: CFString) -> SecKey? {
            SecKeyCreateWithData(d as CFData, [kSecAttrKeyType: type, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary, nil)
        }
        if let rsa = blocks(pem, "RSA PRIVATE KEY").first { return make(rsa, kSecAttrKeyTypeRSA) }
        // CryptoKit reads SEC1 and PKCS#8 EC keys; x963 (04 || X || Y || K) is what SecKey wants
        if let k = try? P256.Signing.PrivateKey(pemRepresentation: pem) { return make(k.x963Representation, kSecAttrKeyTypeECSECPrimeRandom) }
        if let k = try? P384.Signing.PrivateKey(pemRepresentation: pem) { return make(k.x963Representation, kSecAttrKeyTypeECSECPrimeRandom) }
        // PKCS#8 RSA: SEQUENCE { INTEGER, SEQUENCE { algorithm }, OCTET STRING { PKCS#1 } }
        guard let p8 = blocks(pem, "PRIVATE KEY").first else { return nil }
        var d = DER(p8)
        guard d.enter(0x30) != nil, d.skip(0x02), d.skip(0x30), let inner = d.content(0x04) else { return nil }
        return make(inner, kSecAttrKeyTypeRSA)
    }

    static let label = "signieren-local-tls"

    /// Certificate and key go into the app's own keychain just long enough to get a SecIdentity (removed by `clean()`).
    static func identity(cert: Data, key: SecKey) throws -> SecIdentity {
        clean()
        guard let c = SecCertificateCreateWithData(nil, cert as CFData) else { throw OfflineError("Zertifikat nicht lesbar.") }
        let ok = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: c, kSecAttrLabel: label] as CFDictionary, nil) == errSecSuccess
            && SecItemAdd([kSecClass: kSecClassKey, kSecValueRef: key, kSecAttrLabel: label, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as CFDictionary, nil) == errSecSuccess
        var out: CFTypeRef?
        guard ok, SecItemCopyMatching([kSecClass: kSecClassIdentity, kSecAttrLabel: label, kSecReturnRef: true] as CFDictionary, &out) == errSecSuccess, let id = out else {
            throw OfflineError("Zertifikat konnte nicht geladen werden.")
        }
        return id as! SecIdentity
    }

    static func clean() {
        for c in [kSecClassCertificate, kSecClassKey] { SecItemDelete([kSecClass: c, kSecAttrLabel: label] as CFDictionary) }
    }
}

// MARK: UI

struct OfflineSection: View {
    @ObservedObject var model: Model
    @State private var expires: String?
    @State private var tlsEnd: Date?
    @State private var count: Int?
    @State private var pairLine: String?
    @State private var busy = false
    @State private var crash = Crumb.lastCrash

    var body: some View {
        Section {
            if let c = crash {
                Label("Letzter Offline-Versuch abgestürzt bei: \(c)", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                Button("Meldung ausblenden") { crash = nil }
            }
            if let p = pairLine { Label(p, systemImage: "qrcode.viewfinder").foregroundStyle(.orange) }
            if let e = expires { Text("Eingerichtet, Profil gilt bis \(e)").foregroundStyle(.green) }
            if let t = tlsEnd { Text("Installieren offline bis \(t.formatted(date: .numeric, time: .omitted))").foregroundStyle(.green) }
            else if expires != nil { Text("Offline-Installieren noch nicht eingerichtet").foregroundStyle(.orange) }
            if expires != nil, let n = count { Text("\(n) Apps offline verfügbar").foregroundStyle(.secondary) }
            Button(busy ? "…" : "Einrichten / Aktualisieren") {
                busy = true
                Task {
                    do { try await OfflineKit.fetch(); refresh(); model.msg = "Offline-Signieren eingerichtet" }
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
            if expires != nil {
                Button("Entfernen", role: .destructive) { OfflineKit.remove(); refresh() }
            }
        } header: { Text("Offline signieren") } footer: {
            Text("Ist der Server nicht erreichbar, signiert die App auf dem iPhone: „Installieren“, „Laden“ und „Hochladen“ funktionieren wie sonst. Schlüssel und Profil liegen nur im Schlüsselbund dieses Geräts.")
        }
        .task { refresh() }
    }

    /// Keychain and library file are read here, not in the body.
    private func refresh() {
        pairLine = OfflineKit.pairLine
        expires = OfflineKit.expires
        tlsEnd = expires != nil && OfflineKit.tlsValid ? OfflineKit.tlsExpiry : nil
        count = expires != nil ? OfflineLibrary.load()?.apps.count : nil
    }
}
