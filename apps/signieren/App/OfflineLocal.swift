import Foundation

/// An app signed on the phone while the server was away: shown in the Apps list at once, handed to the server later.
struct LocalApp: Codable, Identifiable {
    var id: String
    var title: String
    var name: String?  // renamed on the phone
    var bundle: String  // device bundle (the signed one)
    var orig: String
    var version: String
    var ppq: String?
    var source: String?  // source apps: the source and the app in it (installing again downloads the newest)
    var sourceBundle: String?
    var icon: String?  // https icon of a source app
    var ipa: String?  // uploads and links: file name of the kept ORIGINAL (unsigned) IPA
    var uploaded: Bool?  // the original went to the server, waiting for its library entry
    var rejected: Bool?  // the server refused the upload (4xx): no more tries, remove the row by hand
    var customBundle: String?  // set by a rename with "Bundle-ID anpassen"
    var added: Double

    /// The row for the Apps list (same type as a server app, id prefixed "local:").
    var item: AppItem? {
        let d: [String: Any] = ["id": "local:" + id, "title": name ?? title, "version": version, "bundle": orig, "icon": icon ?? "", "install": "", "update": false,
                                "orig": orig, "device_bundle": bundle, "resignable": true, "t": added, "local": true, "ppq": ppq ?? ""]
        return (try? JSONSerialization.data(withJSONObject: d)).flatMap { try? JSONDecoder().decode(AppItem.self, from: $0) }
    }
}

enum Local {
    private static var file: URL { OfflineLibrary.dir.appendingPathComponent("local.json") }
    private static let origDir: URL = {
        let u = OfflineLibrary.dir.appendingPathComponent("orig", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    static func load() -> [LocalApp] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([LocalApp].self, from: $0) } ?? [] }
    static func save(_ l: [LocalApp]) { try? JSONEncoder().encode(l).write(to: file, options: .atomic) }

    /// New record, or the existing one of the same source app updated (id, name and date stay).
    static func add(_ a: LocalApp) {
        var l = load()
        if let s = a.source, let i = l.firstIndex(where: { $0.source == s && $0.sourceBundle == a.sourceBundle }) {
            l[i].version = a.version; l[i].bundle = a.bundle; l[i].ppq = a.ppq; l[i].icon = a.icon
        } else { l.append(a) }
        save(l)
    }

    static func remove(_ a: LocalApp) {
        save(load().filter { $0.id != a.id })
        if let f = a.ipa { try? FileManager.default.removeItem(at: origDir.appendingPathComponent(f)) }
    }

    /// Copies an IPA the user picked or a link delivered; the original stays until the server has it.
    static func keep(_ ipa: URL) throws -> String {
        let name = UUID().uuidString + ".ipa"
        let scoped = ipa.startAccessingSecurityScopedResource()
        defer { if scoped { ipa.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: ipa, to: origDir.appendingPathComponent(name))
        return name
    }

    static func url(_ name: String) -> URL { origDir.appendingPathComponent(name) }
    static func drop(_ name: String) { try? FileManager.default.removeItem(at: origDir.appendingPathComponent(name)) }
}

/// Apps this device installed through Signieren (any way), so a rename knows whether a new bundle ID makes a second app.
enum Installed {
    private static let key = "offlineInstalled"
    static func has(_ id: String) -> Bool { id.hasPrefix("local:") || (UserDefaults.standard.dictionary(forKey: key)?[id] != nil) }
    static func mark(_ id: String, _ version: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        if d[id] == nil { d[id] = version; UserDefaults.standard.set(d, forKey: key) }
    }
    static func clear(_ id: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        d[id] = nil
        UserDefaults.standard.set(d, forKey: key)
    }
}

/// com.atakan.<name as lowercase letters and digits, umlauts transliterated> (+ the app's PPQ): a preview of what the server forms.
enum BundleName {
    static func slug(_ name: String) -> String {
        var s = name.lowercased()
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")] { s = s.replacingOccurrences(of: a, with: b) }
        s = s.folding(options: .diacriticInsensitive, locale: nil)
        return String(String.UnicodeScalarView(s.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }))
    }

    static func preview(_ name: String, ppq: String?) -> String? {
        let s = slug(name)
        guard !s.isEmpty else { return nil }
        return "com.atakan." + s + ((ppq ?? "").isEmpty ? "" : "." + (ppq ?? ""))
    }
}
