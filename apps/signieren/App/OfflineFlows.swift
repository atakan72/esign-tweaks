import SwiftUI
import UserNotifications

// Transparent offline mode: when the server cannot be reached, the existing buttons sign on the iPhone.

// MARK: library snapshot from GET /api/offline-kit (Application Support; the key itself stays in the Keychain)

struct OfflineLibrary: Codable {
    struct Src: Codable { var url: String; var bundle: String; var version: String? }
    struct App: Codable, Identifiable {
        var id: String
        var title: String
        var version: String?
        var orig_bundle: String
        var target_bundle: String
        var source: Src?
        var opts: OfflineOpts?
        var explicit: [String]?
        var dylibs: [String: String]?
        var icon: String?
    }
    var apps: [App]
    var profiles: [String: String]?
    var sources: [String]?
    var gh_releases: [String: String]?
    var defaults: [String]?
    var ppq_default: Bool?

    static let dir: URL = {
        var u = URL.applicationSupportDirectory.appendingPathComponent("OfflineLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()
    private static var file: URL { dir.appendingPathComponent("library.json") }

    static func load() -> OfflineLibrary? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(OfflineLibrary.self, from: $0) } }
    static func save(_ l: OfflineLibrary) { try? JSONEncoder().encode(l).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    static func remove() { try? FileManager.default.removeItem(at: file) }

    static var pendingFile: URL { dir.appendingPathComponent("pending.json") }
    static var renamesFile: URL { dir.appendingPathComponent("pending-renames.json") }
}

/// Apps installed offline from a source: the server adopts them at the next contact (same PPQ suffix, so the data survives).
struct PendingApp: Codable { var source, bundle, title: String; var ppq: String? }

enum Pending {
    static func load() -> [PendingApp] { (try? Data(contentsOf: OfflineLibrary.pendingFile)).flatMap { try? JSONDecoder().decode([PendingApp].self, from: $0) } ?? [] }
    static func save(_ l: [PendingApp]) { try? JSONEncoder().encode(l).write(to: OfflineLibrary.pendingFile, options: .atomic) }
    static func add(_ p: PendingApp) { save(load().filter { !($0.source == p.source && $0.bundle == p.bundle) } + [p]) }
    static func remove(_ p: PendingApp) { save(load().filter { !($0.source == p.source && $0.bundle == p.bundle) }) }
}

/// Rename made offline: sent to the server (with the app's other options unchanged) at the next contact.
struct PendingRename: Codable {
    var id, name: String
    var renameBundle: Bool?
    static func load() -> [PendingRename] { (try? Data(contentsOf: OfflineLibrary.renamesFile)).flatMap { try? JSONDecoder().decode([PendingRename].self, from: $0) } ?? [] }
    static func save(_ l: [PendingRename]) { try? JSONEncoder().encode(l).write(to: OfflineLibrary.renamesFile, options: .atomic) }
}

// MARK: network (https only)

extension Server {
    /// Online/offline decision for one action: /api/state with a short timeout.
    static var lastOK: Date?  // last contact / last failure: no probe within 15 s of either
    static var lastFail: Date?

    static func reachable() async -> Bool {
        if let t = lastOK, Date().timeIntervalSince(t) < 15 { return true }
        if let t = lastFail, Date().timeIntervalSince(t) < 15 { return false }
        guard let base, let u = URL(string: "/api/health", relativeTo: base) else { return false }
        var r = URLRequest(url: u, timeoutInterval: 3)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, resp) = try? await URLSession.shared.data(for: r), let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            lastFail = Date(); lastOK = nil
            return false
        }
        lastOK = Date(); lastFail = nil
        return true
    }
}

enum Net {
    /// Small https download (source JSON): streamed to a temp file with the same cap as IPAs, so nothing huge is read into memory.
    static func get(_ s: String, max: Int = 20 << 20) async throws -> Data {
        guard let u = URL(string: s), u.scheme == "https" else { throw OfflineError("Nur https-Adressen erlaubt.") }
        let f = try await Downloader.download(u, max: Int64(max), zip: false, timeout: 20) { _ in }
        defer { try? FileManager.default.removeItem(at: f) }
        return try Data(contentsOf: f)
    }
}

/// IPA download with progress, a size cap and https-only redirects.
final class Downloader: NSObject, URLSessionDownloadDelegate {
    static let cap: Int64 = 4 << 30
    private let max: Int64
    private let zip: Bool
    private var cont: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var tooBig = false
    private let progress: (Double) -> Void

    private init(_ max: Int64, _ zip: Bool, _ progress: @escaping (Double) -> Void) { self.max = max; self.zip = zip; self.progress = progress; super.init() }

    /// Streams to a file in the temp dir. Rejects early when Content-Length exceeds `max` and aborts as soon as the running count does.
    static func download(_ url: URL, max: Int64 = cap, zip: Bool = true, timeout: TimeInterval = 60, progress: @escaping (Double) -> Void) async throws -> URL {
        guard url.scheme == "https" else { throw OfflineError("Nur https-Adressen erlaubt.") }
        let d = Downloader(max, zip, progress)
        return try await withCheckedThrowingContinuation { c in
            d.cont = c
            d.session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
            d.session?.downloadTask(with: URLRequest(url: url, timeoutInterval: timeout)).resume()
        }
    }

    private func finish(_ r: Result<URL, Error>) {
        guard let c = cont else { return }
        cont = nil
        session?.finishTasksAndInvalidate()
        c.resume(with: r)
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        if w > max || e > max { tooBig = true; t.cancel(); return }
        if e > 0 { progress(Double(w) / Double(e)) }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        if let r = t.response as? HTTPURLResponse, !(200..<300).contains(r.statusCode) { return finish(.failure(OfflineError("Download fehlgeschlagen (\(r.statusCode)).")))}
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("dl-" + UUID().uuidString + (zip ? ".ipa" : ".tmp"))
        do {
            try FileManager.default.moveItem(at: loc, to: dst)
            let h = try FileHandle(forReadingFrom: dst)
            defer { try? h.close() }
            let head = try h.read(upToCount: 4)
            guard !zip || head == Data([0x50, 0x4b, 0x03, 0x04]) else {
                try? FileManager.default.removeItem(at: dst)
                return finish(.failure(OfflineError("Keine IPA unter dieser Adresse.")))
            }
            finish(.success(dst))
        } catch { finish(.failure(error)) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(tooBig ? OfflineError("Datei zu groß.") : error)) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest req: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(req.url?.scheme == "https" ? req : nil)
    }
}

// MARK: sources read directly on the phone (same normalisation as the server)

enum OfflineSources {
    static let gh = "https://github.com/releases"
    private static let cacheFile = URL.cachesDirectory.appending(path: "sources.json")

    static func cache(_ r: SourcesResponse) { try? JSONEncoder().encode(r).write(to: cacheFile) }
    static func cached() -> SourcesResponse? { (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(SourcesResponse.self, from: $0) } }

    /// AltStore source apps: newest version is versions[0]; https download only, no betas, not the store app itself.
    static func norm(_ j: Any) -> [SourceApp] {
        guard let apps = (j as? [String: Any])?["apps"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return apps.compactMap { a in
            let v = (a["versions"] as? [[String: Any]])?.first ?? [:]
            guard let url = (v["downloadURL"] as? String) ?? (a["downloadURL"] as? String), url.hasPrefix("https://"),
                  let b = a["bundleIdentifier"] as? String, !b.hasPrefix("gh:"), a["beta"] as? Bool != true, b != "com.rileytestut.AltStore", seen.insert(b).inserted else { return nil }
            return SourceApp(name: a["name"] as? String ?? "?", bundle: b, dev: a["developerName"] as? String ?? "", subtitle: a["subtitle"] as? String ?? "",
                             icon: a["iconURL"] as? String ?? "", version: (v["version"] as? String) ?? (a["version"] as? String) ?? "",
                             size: (v["size"] as? Double) ?? (a["size"] as? Double) ?? 0, url: url,
                             date: (v["date"] as? String) ?? (v["versionDate"] as? String) ?? (a["versionDate"] as? String),
                             desc: (a["localizedDescription"] as? String).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3000)) })
        }
    }

    private static func source(_ url: String) async -> Source {
        do {
            let j = try JSONSerialization.jsonObject(with: try await Net.get(url))
            return Source(url: url, name: ((j as? [String: Any])?["name"] as? String) ?? url, apps: norm(j))
        } catch { return Source(url: url, name: url, apps: [], error: error.localizedDescription) }
    }

    /// Latest release asset per repo (pattern = the server's asset regex).
    private static func github(_ repos: [String: String]) async -> Source {
        var apps = [SourceApp]()
        for (repo, pat) in repos.sorted(by: { $0.key < $1.key }) {
            guard repo.range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) != nil, let re = try? NSRegularExpression(pattern: "^(?:" + pat + ")$"),
                  let d = try? await Net.get("https://api.github.com/repos/\(repo)/releases/latest", max: 8 << 20),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let tag = j["tag_name"] as? String,
                  let a = (j["assets"] as? [[String: Any]])?.first(where: { a in (a["name"] as? String).map { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil } == true }),
                  let url = a["browser_download_url"] as? String else { continue }
            let owner = String(repo.split(separator: "/")[0])
            apps.append(SourceApp(name: String(repo.split(separator: "/")[1].split(separator: "_")[0]), bundle: "gh:" + repo, dev: owner, subtitle: "GitHub-Release " + tag,
                                  icon: "https://github.com/\(owner).png", version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, size: (a["size"] as? Double) ?? 0, url: url, date: j["published_at"] as? String))
        }
        return Source(url: gh, name: "GitHub-Releases", apps: apps)
    }

    static func browse(_ lib: OfflineLibrary) async -> SourcesResponse {
        let urls = lib.sources ?? []
        var found = [String: Source]()
        await withTaskGroup(of: Source.self) { g in
            for u in urls { g.addTask { await source(u) } }
            if let r = lib.gh_releases, !r.isEmpty { g.addTask { await github(r) } }
            for await s in g { found[s.url] = s }
        }
        let list = (urls + [gh]).compactMap { found[$0] }
        let r = SourcesResponse(sources: list, urls: urls)
        if list.contains(where: { !$0.apps.isEmpty }) { cache(r) }
        return r
    }

    /// Download address and version of one library app's source.
    static func find(_ src: OfflineLibrary.Src, _ lib: OfflineLibrary) async throws -> (url: URL, version: String) {
        let app: SourceApp?
        if src.url == gh {
            let repo = String(src.bundle.dropFirst(3))
            guard src.bundle.hasPrefix("gh:"), let pat = lib.gh_releases?[repo] else { throw OfflineError("Quelle nicht in der Offline-Bibliothek.") }
            app = await github([repo: pat]).apps.first
        } else {
            app = norm(try JSONSerialization.jsonObject(with: try await Net.get(src.url))).first { $0.bundle == src.bundle }
        }
        guard let app, let u = app.url.flatMap(URL.init(string:)) else { throw OfflineError("App nicht in der Quelle gefunden.") }
        return (u, app.version ?? "")
    }
}

// MARK: the offline actions behind the existing buttons

struct PickRequest: Identifiable { let id: String; let title: String }

struct SharedIPA: Identifiable { let id = UUID(); let url: URL; var note: String? = nil }

struct ShareSheet: View {
    let url: URL
    var note: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let note { Section { Text(note) } }
                Section {
                    ShareLink("IPA teilen (z. B. für Feather)", item: url)
                } footer: { Text("Direkt installieren geht erst, wenn unter Gerät → Offline signieren das Installations-Zertifikat eingerichtet ist.") }
            }
            .navigationTitle("Signiert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fertig") { dismiss() } }
        }
        .presentationDetents([.medium])
    }
}

struct OfflineHint: View {
    @ObservedObject var model: Model
    var body: some View {
        if model.offline && OfflineKit.expires != nil {
            Label("Server offline – signiert auf dem iPhone", systemImage: "airplane").font(.footnote).foregroundStyle(.orange)
        }
    }
}

@MainActor
enum Offline {
    static var pendingUpdate: String?
    static let updateNotification = Notification.Name("offlineUpdate")
    private static var syncing = false
    private static let notSetUp = "Offline-Signieren nicht eingerichtet (Gerät → Offline signieren → Einrichten)"

    static func installed(_ id: String) -> String? { (UserDefaults.standard.dictionary(forKey: "offlineInstalled") as? [String: String])?[id] }
    private static func setInstalled(_ id: String, _ v: String) {
        var d = UserDefaults.standard.dictionary(forKey: "offlineInstalled") as? [String: String] ?? [:]
        d[id] = v
        UserDefaults.standard.set(d, forKey: "offlineInstalled")
    }

    private static func status(_ m: Model) -> (String) -> Void { { s in Task { @MainActor in m.uploadText = s } } }

    private static func say(_ m: Model, _ text: String) {
        m.uploadText = nil
        m.msg = text  // results of user actions are an alert, never a notification
    }

    private static func fetchIPA(_ m: Model, _ url: URL) async throws -> URL {
        m.uploadText = "Lade …"
        m.progress = 0
        Crumb.set("Download")
        defer { m.progress = nil }
        let f = try await Downloader.download(url) { p in Task { @MainActor in m.progress = p } }
        Crumb.set("Nach dem Download")
        return f
    }

    /// Runs the work (download + sign), then installs through the local server, or offers the share sheet.
    private static func run(_ m: Model, note: String = "", _ work: () async throws -> OfflineSigner.Result) async {
        defer { Crumb.clear() }
        do {
            let r = try await work()
            guard OfflineKit.tlsValid else {
                m.shared = SharedIPA(url: r.ipa, note: "Offline-Installieren noch nicht eingerichtet – IPA teilen.")
                m.uploadText = nil
                return
            }
            m.uploadText = "Installation wird gestartet …"
            do {
                try await LocalInstaller.shared.install(r)
                say(m, "Installation gestartet – bestätige sie auf dem Home-Bildschirm." + note)
            } catch {
                m.shared = SharedIPA(url: r.ipa, note: error.localizedDescription)  // one place for the reason: no alert next to the sheet
                m.uploadText = nil
            }
        } catch {
            m.msg = error.localizedDescription
            m.uploadText = nil
        }
    }

    private static func defaultTweaks(_ lib: OfflineLibrary) -> [(name: String, data: Data)] {
        (lib.defaults ?? []).compactMap { f in
            let id = f.hasSuffix(".dylib") ? String(f.dropLast(6)) : f
            return (try? Data(contentsOf: OfflineTweaks.file(id))).map { (id + ".dylib", $0) }
        }
    }

    /// Library app: download the newest IPA from its source and sign with exactly the server's options.
    static func installLibrary(_ id: String, _ m: Model) async {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        guard let lib = OfflineLibrary.load(), let e = lib.apps.first(where: { $0.id == id }) else {
            m.msg = "Diese App ist noch nicht in der Offline-Bibliothek (einmal online: Gerät → Offline signieren → Aktualisieren)."
            return
        }
        guard e.opts?.jit != true else { m.msg = "JIT-Apps brauchen den Server."; return }
        guard !e.orig_bundle.lowercased().hasPrefix("com.atakan.signieren") else { m.msg = "Signieren selbst nur online aktualisierbar."; return }
        guard let src = e.source else { m.pick = PickRequest(id: e.id, title: e.title); return }  // uploaded IPA: ask for the file
        await run(m) {
            m.uploadText = "Suche Download …"
            let found = try await OfflineSources.find(src, lib)
            let file = try await fetchIPA(m, found.url)
            defer { try? FileManager.default.removeItem(at: file) }
            let r = try await OfflineSigner.sign(ipa: file, plan: try plan(e, expectedOrig: src.url == OfflineSources.gh ? nil : src.bundle), status: status(m))
            setInstalled(id, found.version)
            return r
        }
    }

    /// The server's plan for one library app: its target bundle, options, tweaks and icon.
    private static func plan(_ e: OfflineLibrary.App, expectedOrig: String?) throws -> OfflinePlan {
        try OfflineSigner.checkReserved(e.target_bundle, allowBoost: true)
        var plan = OfflinePlan(bundle: e.target_bundle, expectedOrig: expectedOrig, opts: e.opts ?? OfflineOpts())
        plan.dylibs = (e.dylibs ?? [:]).compactMap { k, v in Data(base64Encoded: v).map { (k, $0) } }
        plan.icon = e.icon.flatMap { Data(base64Encoded: $0) }
        return plan
    }

    /// Library app without a source: sign the IPA the user picked with exactly this app's plan (the IPA must carry the app's original bundle ID).
    static func signPicked(_ id: String, _ file: URL, _ m: Model) async {
        guard let e = OfflineLibrary.load()?.apps.first(where: { $0.id == id }) else { return }
        await run(m) {
            try await OfflineSigner.sign(ipa: file, plan: try plan(e, expectedOrig: e.orig_bundle), status: status(m))
        }
    }

    /// Sources tab "Laden": a new app, remembered so the server adopts it at the next contact.
    static func loadNew(_ m: Model, source: String, app: SourceApp) async {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        guard !app.bundle.lowercased().hasPrefix("com.atakan.") else { m.msg = "Bundle-ID beginnt mit com.atakan. – abgelehnt."; return }
        guard let url = app.url.flatMap(URL.init(string:)) else { m.msg = "Die Quelle nennt keine Download-Adresse."; return }
        let lib = OfflineLibrary.load() ?? OfflineLibrary(apps: [])
        let ppq = Pending.load().first { $0.source == source && $0.bundle == app.bundle }?.ppq ?? (lib.ppq_default == true ? OfflineSigner.randomPPQ() : nil)
        await run(m) {
            let file = try await fetchIPA(m, url)
            defer { try? FileManager.default.removeItem(at: file) }
            var plan = OfflinePlan(ppq: ppq)
            plan.expectedOrig = source == OfflineSources.gh ? nil : app.bundle  // by origin, not by the (source-controlled) ID string
            plan.dylibs = defaultTweaks(lib)
            let r = try await OfflineSigner.sign(ipa: file, plan: plan, status: status(m))
            Pending.add(PendingApp(source: source, bundle: app.bundle, title: app.name, ppq: ppq))
            Local.add(LocalApp(id: UUID().uuidString, title: app.name, bundle: r.bundle, orig: r.orig, version: r.version, ppq: ppq, source: source,
                               sourceBundle: app.bundle, icon: app.icon, added: Date().timeIntervalSince1970))
            m.locals = Local.load()
            return r
        }
    }

    /// Own IPA (Hochladen tab or a link): signed as a new app; there is no source to adopt it from later.
    static func signNew(_ m: Model, ipa: URL, delete: Bool = false) async {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        let lib = OfflineLibrary.load() ?? OfflineLibrary(apps: [])
        await run(m, note: " Sie steht in der Liste und geht beim nächsten Server-Kontakt an den Server.") {
            defer { if delete { try? FileManager.default.removeItem(at: ipa) } }
            let ppq = lib.ppq_default == true ? OfflineSigner.randomPPQ() : nil
            var plan = OfflinePlan(ppq: ppq)
            plan.dylibs = defaultTweaks(lib)
            let kept = try Local.keep(ipa)  // the original stays for the upload
            do {
                let r = try await OfflineSigner.sign(ipa: Local.url(kept), plan: plan, status: status(m))
                Local.add(LocalApp(id: UUID().uuidString, title: r.name, bundle: r.bundle, orig: r.orig, version: r.version, ppq: ppq, ipa: kept, added: Date().timeIntervalSince1970))
                m.locals = Local.load()
                return r
            } catch { Local.drop(kept); throw error }
        }
    }

    static func fetchLink(_ link: String, _ m: Model) async {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        guard let u = URL(string: link), u.scheme == "https" else { m.msg = "Nur https-Links."; return }
        do { await signNew(m, ipa: try await fetchIPA(m, u), delete: true) } catch { Crumb.clear(); m.msg = error.localizedDescription; m.uploadText = nil }
    }

    /// Rename without a server: the next offline signing uses it, the server gets it later.
    static func rename(_ a: AppItem, _ name: String, _ m: Model, renameBundle: Bool = false) {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        var nb: String?
        if renameBundle {
            guard let b = BundleName.preview(name, ppq: a.ppq), (try? OfflineSigner.checkReserved(b, allowBoost: false)) != nil else { m.msg = "Aus dem Namen lässt sich keine gültige Bundle-ID bilden."; return }
            nb = b
        }
        if var lib = OfflineLibrary.load(), let i = lib.apps.firstIndex(where: { $0.id == a.id }) {
            var o = lib.apps[i].opts ?? OfflineOpts()
            o.name = name
            lib.apps[i].opts = o
            if let nb { lib.apps[i].target_bundle = nb }
            OfflineLibrary.save(lib)
        }
        PendingRename.save(PendingRename.load().filter { $0.id != a.id } + [PendingRename(id: a.id, name: name, renameBundle: nb != nil ? true : nil)])
        m.msg = "Name gemerkt: Der Server bekommt ihn beim nächsten Kontakt, das nächste Offline-Signieren nutzt ihn schon."
    }

    /// Server reachable again: hand the offline-installed source apps over (same PPQ suffix, so their data survives).
    static func syncPending(_ m: Model) async {
        struct Body: Encodable { var source, bundle, name: String; var ppq: String? }
        guard !syncing else { return }
        syncing = true  // before the first await: overlapping loads must not upload twice
        defer { syncing = false }
        await syncLocal(m)
        let items = Pending.load(), renames = PendingRename.load()
        guard !items.isEmpty || !renames.isEmpty else { return }
        var any = false
        for r in renames {
            guard let a = m.state?.apps.first(where: { $0.id == r.id }) else { PendingRename.save(PendingRename.load().filter { $0.id != r.id }); continue }  // app is gone
            guard let (code, _) = try? await Server.postJSON("/api/apps/\(r.id)/options", OptionsBody(from: a, name: r.name, renameBundle: r.renameBundle == true)) else { continue }  // network error: retry later
            if code >= 500 { continue }  // server trouble: retry; 2xx and 4xx are final
            PendingRename.save(PendingRename.load().filter { $0.id != r.id })
            any = true
        }
        for p in items {
            guard let (code, _) = try? await Server.postJSON("/api/source-install", Body(source: p.source, bundle: p.bundle, name: p.title, ppq: p.ppq)) else { continue }
            if code >= 500 { continue }
            Pending.remove(p)
            any = true
        }
        if any { await m.load() }
    }

    /// Apps list row of a local app: sign again (sources: newest version from the source, uploads: the kept original) and install.
    static func installLocal(_ a: AppItem, _ m: Model) async {
        guard OfflineKit.expires != nil else { m.msg = notSetUp; return }
        guard let l = Local.load().first(where: { "local:" + $0.id == a.id }) else { return }
        let lib = OfflineLibrary.load() ?? OfflineLibrary(apps: [])
        await run(m) {
            var plan = OfflinePlan(expectedOrig: l.orig, ppq: l.ppq)
            plan.opts.name = l.name
            if let b = l.customBundle { try OfflineSigner.checkReserved(b, allowBoost: false); plan.bundle = b }
            plan.dylibs = defaultTweaks(lib)
            if let s = l.source, let sb = l.sourceBundle {
                let found = try await OfflineSources.find(.init(url: s, bundle: sb, version: nil), lib)
                let file = try await fetchIPA(m, found.url)
                defer { try? FileManager.default.removeItem(at: file) }
                plan.expectedOrig = s == OfflineSources.gh ? nil : sb
                let r = try await OfflineSigner.sign(ipa: file, plan: plan, status: status(m))
                var all = Local.load()
                if let i = all.firstIndex(where: { $0.id == l.id }) { all[i].version = r.version; Local.save(all); m.locals = all }
                return r
            }
            guard let f = l.ipa else { throw OfflineError("Das Original dieser App fehlt.") }
            return try await OfflineSigner.sign(ipa: Local.url(f), plan: plan, status: status(m))
        }
    }

    /// Drops a stuck local row with its kept original and any pending hand-over of the same source app.
    static func removeLocal(_ a: AppItem, _ m: Model) {
        guard let l = Local.load().first(where: { "local:" + $0.id == a.id }) else { return }
        if let s = l.source, let b = l.sourceBundle { Pending.save(Pending.load().filter { !($0.source == s && $0.bundle == b) }) }
        Local.remove(l)
        m.locals = Local.load()
    }

    static func renameLocal(_ a: AppItem, _ name: String, _ m: Model, renameBundle: Bool = false) {
        var all = Local.load()
        guard let i = all.firstIndex(where: { "local:" + $0.id == a.id }) else { return }
        if renameBundle {
            guard let b = BundleName.preview(name, ppq: all[i].ppq), (try? OfflineSigner.checkReserved(b, allowBoost: false)) != nil else { m.msg = "Aus dem Namen lässt sich keine gültige Bundle-ID bilden."; return }
            all[i].customBundle = b
            all[i].bundle = b
        }
        all[i].name = name
        Local.save(all)
        m.locals = all
    }

    /// The server's app for a local one: same device bundle, or (after a bundle rename, once handed over) the same original ID.
    private static func adopted(_ l: LocalApp, in server: [AppItem]) -> AppItem? {
        if let a = server.first(where: { ($0.device_bundle ?? $0.bundle ?? "") == l.bundle }) { return a }
        let handedOver = l.uploaded == true || (l.source != nil && l.customBundle != nil && !Pending.load().contains { $0.source == l.source && $0.bundle == l.sourceBundle })
        return handedOver ? server.first { $0.orig == l.orig } : nil
    }

    /// Server reachable: local apps the server has by now (same device bundle) are dropped with their kept original; uploads whose original is still
    /// local go to the server (PUT /upload?ppq=…, the server derives the same device bundle from original ID + ppq).
    static func syncLocal(_ m: Model) async {
        guard !m.offline, let server = m.state?.apps else { return }
        for l in Local.load() {
            if let hit = adopted(l, in: server) {
                if l.name != nil || l.customBundle != nil {
                    _ = try? await Server.postJSON("/api/apps/\(hit.id)/options", OptionsBody(from: hit, name: l.name ?? hit.title, renameBundle: l.customBundle != nil))
                }
                Local.remove(l)
                continue
            }
            guard l.uploaded != true, l.rejected != true, let f = l.ipa, let base = Server.base, var c = URLComponents(url: base.appendingPathComponent("upload"), resolvingAgainstBaseURL: false) else { continue }
            if let p = l.ppq { c.queryItems = [URLQueryItem(name: "ppq", value: p)] }
            guard let u = c.url else { continue }
            var r = URLRequest(url: u)
            r.httpMethod = "PUT"
            r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 900
            guard let (_, resp) = try? await URLSession(configuration: cfg).upload(for: r, fromFile: Local.url(f)), let code = (resp as? HTTPURLResponse)?.statusCode else { continue }  // network error: retry later
            if code >= 500 { continue }
            var all = Local.load()
            if let i = all.firstIndex(where: { $0.id == l.id }) { if (200..<300).contains(code) { all[i].uploaded = true } else { all[i].rejected = true }; Local.save(all) }
        }
        m.locals = Local.load()
    }

    /// Background check while offline: newer source versions than the library knows -> "Update für X".
    static func notifyUpdates() async {
        guard OfflineKit.expires != nil, let lib = OfflineLibrary.load() else { return }
        guard await MainActor.run(body: { UIApplication.shared.applicationState != .active }) else { return }  // in the app: no notification
        let browse = await OfflineSources.browse(lib)
        var seen = UserDefaults.standard.stringArray(forKey: "offlineNotified") ?? []
        for e in lib.apps {
            guard let s = e.source, e.opts?.jit != true, !e.orig_bundle.lowercased().hasPrefix("com.atakan.signieren"),
                  let v = browse.sources.first(where: { $0.url == s.url })?.apps.first(where: { $0.bundle == s.bundle })?.version, !v.isEmpty,
                  v != (installed(e.id) ?? s.version), !seen.contains(e.id + "@" + v) else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Update für \(e.title)"
            c.body = "Version \(v) – tippen zum Installieren."
            c.categoryIdentifier = "OFFLINE_UPDATE"
            c.userInfo = ["offlineUpdate": e.id]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "offline-" + e.id, content: c, trigger: nil))
            seen.append(e.id + "@" + v)
        }
        UserDefaults.standard.set(Array(seen.suffix(200)), forKey: "offlineNotified")
    }
}

extension Model {
    /// Library app "Installieren"/"Aktualisieren": the server's link when it answers, else signed on the device.
    func install(_ a: AppItem) async {
        if a.local == true { await Offline.installLocal(a, self); return }
        guard await Server.reachable() else { await Offline.installLibrary(a.id, self); return }
        if let u = URL(string: a.install) { await UIApplication.shared.open(u); Installed.mark(a.id, a.version) }
        if a.update { _ = try? await Server.post("/api/apps/\(a.id)/seen"); await load() }
    }

    func installSource(_ s: Source, _ a: SourceApp) async {
        if await Server.reachable() { await perform("/api/source-install", ["source": s.url, "bundle": a.bundle, "name": a.name]) }
        else { await Offline.loadNew(self, source: s.url, app: a) }
    }

    /// Name on the home screen: the options call with the app's other options unchanged, or remembered while offline.
    func rename(_ a: AppItem, _ name: String, renameBundle: Bool = false) async {
        let n = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        if a.local == true { Offline.renameLocal(a, n, self, renameBundle: renameBundle); return }
        if await Server.reachable() {
            await perform("/api/apps/\(a.id)/options", OptionsBody(from: a, name: n, renameBundle: renameBundle))
            if renameBundle && msg == nil { Installed.clear(a.id) }  // the new bundle is a new app on the device
        } else { Offline.rename(a, n, self, renameBundle: renameBundle) }
    }

    func fetchLink(_ url: String) async {
        if await Server.reachable() { await perform("/api/fetch", ["url": url]) } else { await Offline.fetchLink(url, self) }
    }

    func runPendingUpdate() async {
        guard let id = Offline.pendingUpdate else { return }
        Offline.pendingUpdate = nil
        tab = "apps"
        if let a = state?.apps.first(where: { $0.id == id }) { await install(a) } else { await Offline.installLibrary(id, self) }
    }
}
