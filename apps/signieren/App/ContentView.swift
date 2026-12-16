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
    @Published var state: ServerState? = Extras.cachedState()  // the list is there at cold start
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
            Server.lastOK = Date(); Server.lastFail = nil
            jobs = (s.jobs ?? []).filter { $0.state == "läuft" }  // finished/failed ones live in "Verlauf"
            error = nil
            offline = false
            Task { await Extras.afterLoad(s.apps) }
            Task { await OfflineKit.refreshSilently(); await Offline.syncPending(self) }
        } catch {
            if state == nil { state = Extras.cachedState() }
            offline = true
            Server.lastFail = Date(); Server.lastOK = nil
            self.error = "Server nicht erreichbar. Ist Tailscale an?"
        }
    }

    /// The server clears `update` when iOS fetches the IPA, a few seconds after the user confirms: re-read quietly (no error, no spinner).
    func recheckUpdates() async {
        for s in [3.0, 5.0, 12.0] {  // 3 s, 8 s, 20 s after the start
            guard !offline, state?.apps.contains(where: \.update) == true else { return }
            guard (try? await Task.sleep(nanoseconds: UInt64(s * 1e9))) != nil, !Task.isCancelled else { return }
            if let st = try? await Extras.fetchState() { state = st; await Extras.afterLoad(st.apps) }
        }
    }

    @Published var uploadText: String?
    @Published var progress: Double?
    @Published var msg: String?  // errors from the server, shown as an alert
    @Published var pairToken: String?  // from signieren://pair, waiting for the confirmation
    @Published var pick: PickRequest?  // library app without a source: the user picks its IPA
    @Published var locals = Local.load()  // apps signed on the phone, shown until the server has them
    @Published var shared: SharedIPA?  // offline-signed IPA that could not be installed directly

    func installAll() async {
        struct R: Decodable { var count: Int }
        do {
            let (code, data) = try await Server.postJSON("/api/install-all", [String: String]())
            if (200..<300).contains(code), let r = try? JSONDecoder().decode(R.self, from: data) { msg = "\(r.count) Mitteilungen kommen" }
            else { msg = "Fehlgeschlagen (\(code))." }
        } catch { msg = "Server nicht erreichbar. Ist Tailscale an?" }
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
            guard (200..<300).contains(code) else { msg = "Fehler \(code) beim Hochladen."; uploadText = nil; return }
            uploadText = "Wird signiert"
        } catch {
            msg = "Hochladen fehlgeschlagen. Ist Tailscale an?"
            uploadText = nil
            return
        }
        await settle()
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
    @State private var recheck: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $m.tab) {
            AppsTab(m: m).tabItem { Label("Apps", systemImage: "square.grid.2x2") }.tag("apps")
                .badge(m.state?.apps.filter(\.update).count ?? 0)
            SourcesView(model: m).tabItem { Label("Quellen", systemImage: "magnifyingglass") }.tag("quellen")
            UploadView(model: m).tabItem { Label("Hochladen", systemImage: "plus.circle") }.tag("hochladen")
            DeviceView(model: m).tabItem { Label("Gerät", systemImage: "iphone") }.tag("geraet")
        }
        .onChange(of: m.tab) { hideKeyboard() }
        .alert("Hinweis", isPresented: Binding(get: { m.msg != nil }, set: { if !$0 { m.msg = nil } })) {
            Button("OK") {}
        } message: { Text(m.msg ?? "") }
        .sheet(item: $m.shared) { ShareSheet(url: $0.url, note: $0.note) }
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
        .onChange(of: phase) { _, p in
            recheck?.cancel()
            guard p == .active else { return }
            recheck = Task {
                await m.load(); if !m.offline { await SignierenApp.endStaleActivities(running: !m.jobs.isEmpty) }  // one fetch for the list and the activities
                await m.recheckUpdates()
            }
        }
    }
}

/// Toolbar symbol of the Apps, Quellen and Hochladen tabs: spinner and count while jobs run, tap = running jobs and Verlauf.
struct JobsButton: View {
    @ObservedObject var m: Model
    @State private var show = false

    var body: some View {
        Button { show = true } label: {
            if m.jobs.isEmpty { Label("Aufträge und Verlauf", systemImage: "list.bullet.rectangle").labelStyle(.iconOnly) }
            else { HStack(spacing: 3) { ProgressView().controlSize(.small); Text("\(m.jobs.count)").font(.caption2.bold()) } }
        }
        .sheet(isPresented: $show) {
            NavigationStack {
                HistoryView(running: m.jobs).toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { show = false } } }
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
    @State private var removing: AppItem?
    @State private var deleting: AppItem?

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
                    if apps.isEmpty && m.state != nil {
                        if query.isEmpty {
                            ContentUnavailableView {
                                Label("Noch keine Apps", systemImage: "square.grid.2x2")
                            } description: { Text("Lade eine App aus den Quellen oder eine IPA von deinem Gerät.") } actions: {
                                Button("Zu den Quellen") { m.tab = "quellen" }.buttonStyle(.borderedProminent)
                            }
                        } else { ContentUnavailableView.search(text: query) }
                    }
                    ForEach(apps) { a in
                        Group { if a.local == true { row(a) } else { NavigationLink(value: a.id) { row(a) } } }
                            .swipeActions(edge: .trailing) {
                                if a.local == true { Button("Entfernen", role: .destructive) { removing = a } }
                                else { Button("Löschen", role: .destructive) { deleting = a } }
                                if a.resignable == true { Button("Umbenennen") { startRename(a) }.tint(.orange) }
                            }
                            .swipeActions(edge: .leading) {
                                Button(a.update ? "Aktualisieren" : "Installieren") { Task { await m.install(a) } }.tint(.blue)
                                if a.local != true { Button("Neu signieren") { Task { await m.resign(a) } }.tint(.indigo) }
                            }
                            .contextMenu {
                                Button(a.update ? "Aktualisieren" : "Installieren", systemImage: "arrow.down.circle") { Task { await m.install(a) } }
                                if a.local != true { Button("Neu signieren", systemImage: "signature") { Task { await m.resign(a) } } }
                                if a.resignable == true { Button("Umbenennen", systemImage: "pencil") { startRename(a) } }
                                if a.local != true { Button("Duplizieren", systemImage: "plus.square.on.square") { Task { await m.perform("/api/apps/\(a.id)/duplicate", [String: String]()) } } }
                                Button("Bundle-ID kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.device_bundle ?? a.bundle ?? "" }
                                if a.local == true { Button("Entfernen", systemImage: "trash", role: .destructive) { removing = a } }
                                else { Button("Löschen", systemImage: "trash", role: .destructive) { deleting = a } }
                            }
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
            .keyboardDone()
            .searchable(text: $query, prompt: "Apps suchen")
            .navigationDestination(for: String.self) { id in
                if let a = m.state?.apps.first(where: { $0.id == id }) { AppDetail(app: a, model: m) }
            }
            .confirmationDialog("Alle Apps neu signieren?", isPresented: $confirmResign, titleVisibility: .visible) {
                Button("Neu signieren") { Task { await m.run("/api/resign-all") } }
            }
            .sheet(item: $renaming) { RenameSheet(app: $0, m: m) }
            .confirmationDialog("Lokale App entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("Entfernen", role: .destructive) { if let a = removing { Offline.removeLocal(a, m) } }
            } message: { Text("Der Eintrag und das gemerkte Original werden gelöscht. Die App auf dem Home-Bildschirm bleibt.") }
            .confirmationDialog("„\(deleting?.title ?? "")“ löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    if let a = deleting { Task { await m.perform("/api/apps/\(a.id)", [String: String](), method: "DELETE") } }
                }
            } message: { Text("Die App wird aus der Bibliothek entfernt. Auf dem Home-Bildschirm bleibt sie bis zum Ablauf des Profils.") }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    JobsButton(m: m)
                    Button { Task { await m.run("/api/updates") } } label: { Label("Nach Updates suchen", systemImage: "arrow.triangle.2.circlepath").labelStyle(.iconOnly) }
                    Button { confirmResign = true } label: { Label("Alle Apps neu signieren", systemImage: "signature").labelStyle(.iconOnly) }
                }
            }
            .refreshable { await m.load() }
        }
    }

    private func startRename(_ a: AppItem) { renaming = a }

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
            Button(a.update ? "Aktualisieren" : "Installieren") { Task { await m.install(a) } }
                .buttonStyle(.borderedProminent).controlSize(.regular)
                .disabled(m.uploadText != nil)  // an action is running
                .accessibilityLabel("\(a.title) \(a.update ? "aktualisieren" : "installieren")")
        }
    }
}

/// Last tweak catalog: the detail page shows it at once and refreshes it in the background.
enum TweakCache { static var list: [Tweak] = [] }

struct AppDetail: View {
    let app: AppItem
    @ObservedObject var model: Model
    @State private var tweaks: [Tweak] = []
    @State private var privacy: Privacy?
    @State private var asking: Tweak?
    @State private var value = ""
    @State private var error: String?
    @State private var name: String
    @State private var bundleOn: Bool
    @Environment(\.openURL) private var openURL

    init(app: AppItem, model: Model) {
        self.app = app
        self.model = model
        _tweaks = State(initialValue: TweakCache.list)
        _bundleOn = State(initialValue: !Installed.has(app.id))
        _name = State(initialValue: app.opts?.name ?? "")
    }

    private func isOn(_ t: Tweak) -> Bool { app.opts?.dylibs?.contains("\(t.id).dylib") ?? false }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            Section {
                Button(app.update ? "Aktualisieren" : "Installieren") { Task { await model.install(app) } }
                NavigationLink("Netzwerk-Log") { NetlogView(app: app) }
            }
            Section {
                if app.resignable == true { TextField("Name", text: $name, prompt: Text(app.title)) }
                let bundle = app.device_bundle ?? app.bundle ?? "–"
                HStack {
                    Text(bundle).font(.footnote.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button { UIPasteboard.general.string = bundle; model.msg = "Bundle-ID kopiert" } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                }
                if app.resignable == true {
                    Button("Name speichern") { Task { await model.rename(app, name, renameBundle: bundleOn) } }
                        .disabled(name.trimmingCharacters(in: .whitespaces) == (app.opts?.name ?? ""))
                }
            } header: { Text("Name auf dem Home-Bildschirm") } footer: { Text("Darunter die Bundle-ID auf dem Gerät. „Speichern & neu signieren“ unten übernimmt den Namen ebenfalls.") }
            BundleRenameSection(app: app, name: name, on: $bundleOn)
            AppExtras(app: app, model: model)
            OptionsSections(app: app, model: model, name: $name, renameBundle: $bundleOn)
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
        .keyboardDone()
        .task { await reload() }
        .refreshable { await reload(); await model.load() }
        .alert(asking?.param ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            TextField("Wert", text: $value)
            Button("Hinzufügen") { if let t = asking { send(t, value) } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func reload() async {
        if let t = try? await Server.get("/api/tweaks", as: [Tweak].self) { tweaks = t; TweakCache.list = t }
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
        error = nil
        await model.perform(path, body)  // job follow and a failure alert like the other options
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

/// "Bundle-ID anpassen": switch, live preview of the new ID and the warning for an app that is already installed.
struct BundleRenameSection: View {
    let app: AppItem
    let name: String
    @Binding var on: Bool

    var body: some View {
        if app.resignable == true {
            Section {
                Toggle("Bundle-ID anpassen", isOn: $on)
                if on {
                    if let b = BundleName.preview(name.isEmpty ? app.title : name, ppq: app.ppq) {
                        Text(b).font(.footnote.monospaced()).textSelection(.enabled)
                        if (try? OfflineSigner.checkReserved(b, allowBoost: false)) == nil { Text("Diese ID ist reserviert.").font(.footnote).foregroundStyle(.red) }
                    } else { Text("Aus diesem Namen lässt sich keine ID bilden.").font(.footnote).foregroundStyle(.red) }
                    if Installed.has(app.id) { Text("Installiert sich als neue App – Daten der alten bleiben in der alten App.").font(.footnote).foregroundStyle(.orange) }
                }
            }
        }
    }
}

struct RenameSheet: View {
    let app: AppItem
    @ObservedObject var m: Model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var bundleOn: Bool
    @FocusState private var focus: Bool

    init(app: AppItem, m: Model) {
        self.app = app
        self.m = m
        _name = State(initialValue: app.opts?.name?.isEmpty == false ? app.opts!.name! : app.title)
        _bundleOn = State(initialValue: !Installed.has(app.id))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name auf dem Home-Bildschirm") {
                    TextField("Name", text: $name).focused($focus).submitLabel(.done).onSubmit(save)
                }
                BundleRenameSection(app: app, name: name, on: $bundleOn)
            }
            .navigationTitle("Umbenennen")
            .keyboardDone()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                }
            }
            .task { focus = true }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        hideKeyboard()
        let n = name, on = bundleOn
        dismiss()
        Task { await m.rename(app, n, renameBundle: on) }
    }
}
