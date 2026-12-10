import SwiftUI
import UniformTypeIdentifiers

/// Decodes a JSON string or number as text (netlog fields are not typed strictly).
struct Flex: Decodable {
    var text: String
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s }
        else if let i = try? c.decode(Int.self) { text = String(i) }
        else if let f = try? c.decode(Double.self) { text = String(f) }
        else { text = "" }
    }
}

struct AppItem: Decodable, Identifiable {
    struct Opts: Decodable { var dylibs: [String]?; var name: String?; var docs, minver, rm_ext, rm_uisd, jit, boost, ppq, promotion, gamemode, noglass, rm_watch, rm_schemes, inject_ext: Bool?; var style: String? }
    var id: String
    var title: String
    var version: String
    var bundle: String?
    var icon: String
    var install: String
    var update: Bool
    var opts: Opts?
    var t: Double?
    var u: Double?  // last signed, unix secs
    var orig: String?
    var resignable: Bool?
    var prev: String?
    var pause: Bool?
    var notes: String?
    var size: Int?
    var ppq: String?
    var device_bundle: String?
    var `for`: [String]?
    var local: Bool?  // signed on the phone, not on the server yet
}

struct Job: Decodable, Identifiable {
    var id: String
    var title: String
    var state: String
    var progress: String?
    var error: String?
}

struct ServerState: Decodable {
    struct Status: Decodable {
        var days: Int?; var expires: String?; var team: String?; var profile: String?; var devices: Int?
        var auto: Bool?; var jit: Bool?; var boost: Bool?; var udids: [String]?
        var family: [String]?; var ppq_default: Bool?
    }
    var apps: [AppItem]
    var status: Status
    var jobs: [Job]?
}

struct Tweak: Decodable, Identifiable {
    var id: String
    var name: String
    var desc: String
    var param: String?
    init(id: String) { self.id = id; name = id; desc = ""; param = nil }
    enum K: String, CodingKey { case id, name, desc, description, param }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        desc = (try? c.decode(String.self, forKey: .desc)) ?? (try? c.decode(String.self, forKey: .description)) ?? ""
        param = try? c.decode(String.self, forKey: .param)
    }
}

struct Privacy: Decodable {
    struct Perm: Decodable { var key: String; var text: String }
    var trackers: [String]
    var permissions: [Perm]
}

struct Netlog: Decodable {
    struct Host: Decodable {
        var host: String
        var count: Int
        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            host = try c.decode(Flex.self).text
            count = Int(try c.decode(Flex.self).text) ?? 0
        }
    }
    struct Recent: Decodable, Identifiable {
        var id = UUID()
        var t: String, m: String, h: String, p: String
        enum K: String, CodingKey { case t, m, h, p }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            t = (try? c.decode(Flex.self, forKey: .t).text) ?? ""
            m = (try? c.decode(Flex.self, forKey: .m).text) ?? ""
            h = (try? c.decode(Flex.self, forKey: .h).text) ?? ""
            p = (try? c.decode(Flex.self, forKey: .p).text) ?? ""
        }
    }
    var hosts: [Host]
    var recent: [Recent]
    var total: Int?
}

@MainActor
final class Model: ObservableObject {
    @Published var state: ServerState?
    @Published var jobs: [Job] = []
    @Published var error: String?
    @Published var offline = false
    @Published var tab = "apps"
    @Published var path: [String] = []
    @Published var addURL: String?
    @Published var done = 0  // bumps when a followed job ends (haptic)
    @Published var failed = false

    func load() async {
        guard Server.base != nil else { error = "Diese App muss über deinen Signier-Server installiert werden."; return }
        do {
            let s = try await Extras.fetchState()
            state = s
            jobs = (s.jobs ?? []).filter { $0.state == "läuft" }  // finished/failed ones live in "Verlauf"
            error = nil
            offline = false
            Task { await Extras.afterLoad(s.apps) }
            Task { await OfflineKit.refreshSilently(); await Offline.syncPending(self) }
        } catch {
            if state == nil { state = Extras.cachedState() }
            offline = true
            self.error = "Server nicht erreichbar. Ist Tailscale an?"
        }
    }

    @Published var uploadText: String?
    @Published var progress: Double?
    @Published var notice: String?
    @Published var msg: String?  // errors from the server, shown as an alert
    @Published var pick: PickRequest?  // library app without a source: the user picks its IPA
    @Published var locals = Local.load()  // apps signed on the phone, shown until the server has them
    @Published var shared: SharedIPA?  // offline-signed IPA that could not be installed directly

    func installAll() async {
        struct R: Decodable { var count: Int }
        do {
            let (code, data) = try await Server.postJSON("/api/install-all", [String: String]())
            if (200..<300).contains(code), let r = try? JSONDecoder().decode(R.self, from: data) { notice = "\(r.count) Mitteilungen kommen" }
            else { notice = "Fehlgeschlagen (\(code))." }
        } catch { notice = "Server nicht erreichbar. Ist Tailscale an?" }
    }

    /// .ipa opened from Files/Share: PUT the raw file to /upload (the server signs it), then refresh the list.
    func upload(_ file: URL) async {
        guard let base = Server.base else { uploadText = "Diese App muss über deinen Signier-Server installiert werden."; return }
        if !(await Server.reachable()) { await Offline.signNew(self, ipa: file); return }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        var r = URLRequest(url: base.appendingPathComponent("upload"))
        r.httpMethod = "PUT"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 900  // the answer may wait for the signing
        let prog = UploadProgress { [weak self] f in Task { @MainActor in self?.progress = f } }
        uploadText = "Lade \(file.lastPathComponent) hoch …"
        progress = 0
        defer { progress = nil }
        do {
            let (_, resp) = try await URLSession(configuration: cfg).upload(for: r, fromFile: file, delegate: prog)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            uploadText = (200..<300).contains(code) ? "Wird signiert" : "Fehler \(code) beim Hochladen."
        } catch {
            uploadText = "Hochladen fehlgeschlagen. Ist Tailscale an?"
            return
        }
        repeat {
            await load()
            try? await Task.sleep(for: .seconds(2))
        } while jobs.contains { $0.state == "läuft" }
        finished(failed: state?.jobs?.contains { $0.state == "fehler" } == true)
        uploadText = nil
    }

    func run(_ path: String) async { await perform(path, [String: String]()) }
}

final class UploadProgress: NSObject, URLSessionTaskDelegate {
    let onProgress: (Double) -> Void
    init(_ f: @escaping (Double) -> Void) { onProgress = f }
    func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData b: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend total: Int64) {
        if total > 0 { onProgress(Double(sent) / Double(total)) }
    }
}

func iconURL(_ a: AppItem) -> URL? { a.icon.isEmpty ? nil : URL(string: a.icon, relativeTo: Server.base) }

struct ContentView: View {
    @StateObject private var m = Model()
    @State private var pickReq: PickRequest?
    @State private var showPick = false

    var body: some View {
        TabView(selection: $m.tab) {
            AppsTab(m: m).tabItem { Label("Apps", systemImage: "square.grid.2x2") }.tag("apps")
                .badge(m.state?.apps.filter(\.update).count ?? 0)
            SourcesView(model: m).tabItem { Label("Quellen", systemImage: "magnifyingglass") }.tag("quellen")
            UploadView(model: m).tabItem { Label("Hochladen", systemImage: "plus.circle") }.tag("hochladen")
            DeviceView(model: m).tabItem { Label("Gerät", systemImage: "iphone") }.tag("geraet")
        }
        .alert("Hinweis", isPresented: Binding(get: { m.msg != nil }, set: { if !$0 { m.msg = nil } })) {
            Button("OK") {}
        } message: { Text(m.msg ?? "") }
        .sheet(item: $m.shared) { ShareSheet(url: $0.url) }
        .onChange(of: m.pick?.id) { _, _ in
            if let p = m.pick { pickReq = p; m.pick = nil; showPick = true }
        }
        .fileImporter(isPresented: $showPick, allowedContentTypes: [.data]) { r in
            if case .success(let u) = r, let p = pickReq { Task { await Offline.signPicked(p.id, u, m) } }
        }
        .fileDialogMessage("IPA für \(pickReq?.title ?? "die App") wählen")
        .onOpenURL { u in if u.isFileURL { Task { await m.upload(u) } } }
        .modifier(DeepLinks(m: m))
        .onReceive(NotificationCenter.default.publisher(for: Offline.updateNotification)) { _ in Task { await m.runPendingUpdate() } }
        .task { await m.load(); await m.runPendingUpdate() }
    }
}

struct JobRows: View {
    let jobs: [Job]
    var body: some View {
        if !jobs.isEmpty {
            Section("Aufträge") {
                ForEach(jobs) { j in
                    Label("\(j.title): \(j.progress ?? j.state)", systemImage: j.state == "läuft" ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                }
            }
        }
    }
}

struct AppsTab: View {
    @ObservedObject var m: Model
    @Environment(\.openURL) private var openURL
    @AppStorage("sort") private var sort = "new"
    @State private var confirmResign = false
    @State private var query = ""
    @State private var renaming: AppItem?
    @State private var newName = ""
    @State private var showJobs = false

    private var apps: [AppItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let server = m.state?.apps ?? []
        let have = Set(server.map { $0.device_bundle ?? $0.bundle ?? "" })  // merged by device bundle: nothing twice
        let a = (server + m.locals.filter { !have.contains($0.bundle) }.compactMap(\.item)).filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) }
        switch sort {
        case "az": return a.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case "upd": return a.sorted { ($0.u ?? $0.t ?? 0) > ($1.u ?? $1.t ?? 0) }
        default: return a.sorted { ($0.t ?? 0) > ($1.t ?? 0) }
        }
    }

    var body: some View {
        NavigationStack(path: $m.path) {
            List {
                OfflineBanner(model: m)
                if let n = m.notice { Label(n, systemImage: "bell.badge") }
                if let u = m.uploadText {
                    VStack(alignment: .leading) {
                        Text(u)
                        if let p = m.progress, p < 1 { ProgressView(value: p) } else if m.progress != nil { ProgressView() }
                    }
                }
                if let d = m.state?.status.days, d <= 30 {
                    Label("Profil läuft in \(d) Tagen ab (\(m.state?.status.expires ?? "")).", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Section {
                    Picker("Sortierung", selection: $sort) { Text("Neueste").tag("new"); Text("Aktualisiert").tag("upd"); Text("A–Z").tag("az") }.pickerStyle(.segmented)
                    ForEach(apps) { a in
                        Group { if a.local == true { row(a) } else { NavigationLink(value: a.id) { row(a) } } }
                            .swipeActions { if a.resignable == true { Button("Umbenennen") { startRename(a) }.tint(.orange) } }
                            .contextMenu { if a.resignable == true { Button("Umbenennen", systemImage: "pencil") { startRename(a) } } }
                    }
                } header: { Text("Apps (\(apps.count))") } footer: {
                    Text("Bibliothek: \(bytes((m.state?.apps ?? []).reduce(0) { $0 + ($1.size ?? 0) }))")
                }
                Section {
                    Text("Safari: Einstellungen › Apps › Safari › Erweiterungen › Tracker-Blocker / Dunkelmodus einschalten.").font(.footnote).foregroundStyle(.secondary)
                    Link("Apple Weather", destination: URL(string: "https://weatherkit.apple.com/legal-attribution.html")!).font(.footnote)
                }
            }
            .navigationTitle("Apps")
            .searchable(text: $query, prompt: "Apps suchen")
            .navigationDestination(for: String.self) { id in
                if let a = m.state?.apps.first(where: { $0.id == id }) { AppDetail(app: a, model: m) }
            }
            .confirmationDialog("Alle Apps neu signieren?", isPresented: $confirmResign, titleVisibility: .visible) {
                Button("Neu signieren") { Task { await m.run("/api/resign-all") } }
            }
            .sheet(isPresented: $showJobs) {
                NavigationStack {
                    HistoryView(running: m.jobs).toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { showJobs = false } } }
                }
            }
            .alert("Umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Speichern") { if let a = renaming { Task { await m.rename(a, newName) } } }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Name auf dem Home-Bildschirm") }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showJobs = true } label: {
                        if m.jobs.isEmpty { Image(systemName: "list.bullet.rectangle") }
                        else { HStack(spacing: 3) { ProgressView().controlSize(.small); Text("\(m.jobs.count)").font(.caption2.bold()) } }
                    }
                    Button { Task { await m.run("/api/updates") } } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                    Button { confirmResign = true } label: { Image(systemName: "signature") }
                }
            }
            .refreshable { await m.load() }
        }
    }

    private func startRename(_ a: AppItem) { newName = a.opts?.name?.isEmpty == false ? a.opts!.name! : a.title; renaming = a }

    private func row(_ a: AppItem) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: iconURL(a)) { $0.resizable() } placeholder: {
                Text(String(a.title.prefix(1))).font(.title3.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.3))
            }.frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    Text(a.title).font(.headline)
                    if a.local == true { Text("lokal").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1).background(.orange.opacity(0.25), in: .capsule) }
                }
                Text(a.update ? "Update \(a.version)" : a.version).font(.caption).foregroundStyle(a.update ? .green : .secondary)
                Text(a.device_bundle ?? a.bundle ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Installieren") { Task { await m.install(a) } }
                .buttonStyle(.borderedProminent).controlSize(.small)
        }
    }
}

struct AppDetail: View {
    let app: AppItem
    @ObservedObject var model: Model
    @State private var tweaks: [Tweak] = []
    @State private var privacy: Privacy?
    @State private var asking: Tweak?
    @State private var value = ""
    @State private var error: String?
    @State private var name: String
    @Environment(\.openURL) private var openURL

    init(app: AppItem, model: Model) {
        self.app = app
        self.model = model
        _name = State(initialValue: app.opts?.name ?? "")
    }

    private func isOn(_ t: Tweak) -> Bool { app.opts?.dylibs?.contains("\(t.id).dylib") ?? false }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            Section {
                if app.resignable == true { TextField("Name", text: $name, prompt: Text(app.title)) }
                let bundle = app.device_bundle ?? app.bundle ?? "–"
                HStack {
                    Text(bundle).font(.footnote.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button { UIPasteboard.general.string = bundle; model.msg = "Bundle-ID kopiert" } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                }
                if app.resignable == true {
                    Button("Name speichern") { Task { await model.rename(app, name) } }
                        .disabled(name.trimmingCharacters(in: .whitespaces) == (app.opts?.name ?? ""))
                }
            } header: { Text("Name auf dem Home-Bildschirm") } footer: { Text("Darunter die Bundle-ID auf dem Gerät. „Speichern & neu signieren“ unten übernimmt den Namen ebenfalls.") }
            Section {
                Button("Installieren") { Task { await model.install(app) } }
                NavigationLink("Netzwerk-Log") { NetlogView(app: app) }
            }
            AppExtras(app: app, model: model)
            OptionsSections(app: app, model: model, name: $name)
            if let p = privacy {
                Section("Datenschutz") {
                    if p.trackers.isEmpty {
                        Label("Keine bekannten Tracker", systemImage: "checkmark.shield").foregroundStyle(.green)
                    } else {
                        Label("Tracker: " + p.trackers.joined(separator: ", "), systemImage: "exclamationmark.shield").foregroundStyle(.red)
                        if !isOn(Tweak(id: "trackerblock")) {
                            Button("Tracker-Blocker einschalten") { send(Tweak(id: "trackerblock"), nil) }
                        }
                    }
                    ForEach(p.permissions, id: \.key) { perm in
                        VStack(alignment: .leading) {
                            Text(perm.key).font(.caption).foregroundStyle(.secondary)
                            Text(perm.text)
                        }
                    }
                }
            }
            Section("Tweaks") {
                ForEach(tweaks) { t in
                    Toggle(isOn: Binding(get: { isOn(t) }, set: { on in toggle(t, on) })) {
                        VStack(alignment: .leading) {
                            Text(t.name)
                            Text(t.desc).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(app.title)
        .task { await reload() }
        .refreshable { await reload(); await model.load() }
        .alert(asking?.param ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            TextField("Wert", text: $value)
            Button("Hinzufügen") { if let t = asking { send(t, value) } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func reload() async {
        tweaks = (try? await Server.get("/api/tweaks", as: [Tweak].self)) ?? tweaks
        privacy = try? await Server.get("/api/apps/\(app.id)/privacy", as: Privacy.self)
    }

    private func toggle(_ t: Tweak, _ on: Bool) {
        if !on { Task { await post("/api/apps/\(app.id)/untweak", ["name": "\(t.id).dylib"]) } }
        else if t.param != nil { value = ""; asking = t }
        else { send(t, nil) }
    }

    private func send(_ t: Tweak, _ param: String?) {
        var body = ["id": t.id]
        if let param { body["param"] = param }
        Task { await post("/api/apps/\(app.id)/tweak-add", body) }
    }

    private func post(_ path: String, _ body: [String: String]) async {
        do { try await Server.post(path, body); error = nil } catch { self.error = "Fehlgeschlagen." }
        await model.load()
    }
}

struct NetlogView: View {
    let app: AppItem
    @State private var log: Netlog?
    @State private var failed = false

    var body: some View {
        List {
            if failed { Text("Kein Log verfügbar.").foregroundStyle(.secondary) }
            if let l = log {
                Section("Server (\(l.total ?? l.hosts.count) Anfragen)") {
                    ForEach(l.hosts.indices, id: \.self) { i in
                        HStack { Text(l.hosts[i].host).lineLimit(1); Spacer(); Text("\(l.hosts[i].count)").foregroundStyle(.secondary) }
                    }
                }
                Section("Zuletzt") {
                    ForEach(l.recent) { r in
                        VStack(alignment: .leading) {
                            Text("\(r.m) \(r.h)\(r.p)").font(.footnote).lineLimit(2)
                            Text(r.t).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Netzwerk-Log")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do { log = try await Server.get("/api/apps/\(app.id)/netlog", as: Netlog.self); failed = false } catch { failed = true }
    }
}
