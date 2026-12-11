import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension Server {
    /// Any method with an optional body; returns status code and body.
    static func send(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json", timeout: TimeInterval = 60, headers: [String: String] = [:]) async throws -> (Int, Data) {
        guard let base else { throw URLError(.badURL) }
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = method
        r.timeoutInterval = timeout
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let body { r.httpBody = body; r.setValue(type, forHTTPHeaderField: "Content-Type") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    /// nil on success, else the server's {"error"} text.
    static func failure(_ code: Int, _ data: Data) -> String? {
        if (200..<300).contains(code) { return nil }
        struct E: Decodable { var error: String? }
        return (try? JSONDecoder().decode(E.self, from: data))?.error ?? "Fehler \(code)"
    }

    static func url(_ path: String) -> URL? { base.flatMap { URL(string: path, relativeTo: $0) } }
}

extension Model {
    /// Sends the request and follows the job it starts. Returns the answer, or nil (with `msg` set) on an error.
    @discardableResult
    func perform<B: Encodable>(_ path: String, _ body: B, method: String = "POST") async -> Data? {
        do {
            let (code, data) = try await Server.send(method, path, body: JSONEncoder().encode(body))
            if let e = Server.failure(code, data) { msg = e; return nil }
            await settle()
            return data
        } catch {
            msg = "Server nicht erreichbar. Ist Tailscale an?"
            return nil
        }
    }

    func settle() async {
        await load()
        var ran = false
        while !offline, jobs.contains(where: { $0.state == "läuft" }) {  // stop when the server drops mid-job
            ran = true
            try? await Task.sleep(for: .seconds(2))
            await load()
        }
        guard ran else { return }
        let f = state?.jobs?.first(where: { $0.state == "fehler" })
        if let f { msg = "\(f.title): \(f.error ?? "Fehler")" }
        finished(failed: f != nil)
    }

    /// Neu signieren: the options call with the app's current values re-signs it.
    func resign(_ a: AppItem) async {
        await perform("/api/apps/\(a.id)/options", OptionsBody(from: a, name: a.opts?.name ?? ""))
    }

    func finished(failed: Bool) { self.failed = failed; done += 1 }
}

/// The options call resets docs/minver/rm_ext/rm_uisd/jit/boost when missing, so every caller sends the app's current values.
struct OptionsBody: Encodable {
    var name: String; var docs, minver, rm_ext, rm_uisd, jit, boost: Bool; var ppq: Bool?; var rename_bundle: Bool?  // only sent when on
    var promotion, gamemode, noglass, rm_watch, rm_schemes, inject_ext: Bool; var style: String

    init(from a: AppItem, name: String, renameBundle: Bool = false) {
        let o = a.opts
        self.name = name
        rename_bundle = renameBundle ? true : nil
        docs = o?.docs ?? false; minver = o?.minver ?? false; rm_ext = o?.rm_ext ?? false; rm_uisd = o?.rm_uisd ?? false
        jit = o?.jit ?? false; boost = o?.boost ?? false; ppq = nil
        promotion = o?.promotion ?? false; gamemode = o?.gamemode ?? false; noglass = o?.noglass ?? false
        rm_watch = o?.rm_watch ?? false; rm_schemes = o?.rm_schemes ?? false; inject_ext = o?.inject_ext ?? false; style = o?.style ?? ""
    }
}
private struct SharedLink: Identifiable { let id = UUID(); let url: URL }

/// Everything the web page's app sheet has beyond tweaks/privacy: options, icon, tweak file, duplicate, rollback, share, delete.
struct OptionsSections: View {
    let app: AppItem
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @Binding var name: String
    @Binding var renameBundle: Bool
    @State private var docs: Bool
    @State private var minver: Bool
    @State private var rmExt: Bool
    @State private var jit: Bool
    @State private var boost: Bool
    @State private var ppq: Bool
    @State private var promotion: Bool
    @State private var gamemode: Bool
    @State private var noglass: Bool
    @State private var rmWatch: Bool
    @State private var rmSchemes: Bool
    @State private var injectExt: Bool
    @State private var style: String
    @State private var forList: [String]
    @State private var confirmPPQ = false
    @State private var photo: PhotosPickerItem?
    @State private var pickTweak = false
    @State private var link: SharedLink?
    @State private var confirmDelete = false
    @State private var askShare = false
    @State private var shareFor = ""

    init(app: AppItem, model: Model, name: Binding<String>, renameBundle: Binding<Bool>) {
        self.app = app
        self.model = model
        _name = name
        _renameBundle = renameBundle
        let o = app.opts
        _docs = State(initialValue: o?.docs ?? false)
        _minver = State(initialValue: o?.minver ?? false)
        _rmExt = State(initialValue: o?.rm_ext ?? false)
        _jit = State(initialValue: o?.jit ?? false)
        _boost = State(initialValue: o?.boost ?? false)
        _ppq = State(initialValue: o?.ppq ?? false)
        _promotion = State(initialValue: o?.promotion ?? false)
        _gamemode = State(initialValue: o?.gamemode ?? false)
        _noglass = State(initialValue: o?.noglass ?? false)
        _rmWatch = State(initialValue: o?.rm_watch ?? false)
        _rmSchemes = State(initialValue: o?.rm_schemes ?? false)
        _injectExt = State(initialValue: o?.inject_ext ?? false)
        _style = State(initialValue: o?.style ?? "")
        _forList = State(initialValue: app.`for` ?? [])
    }

    private var path: String { "/api/apps/\(app.id)" }

    var body: some View {
        if app.resignable == true {
            Section("Optionen") {
                PhotosPicker("Icon ändern", selection: $photo, matching: .images)
                    .onChange(of: photo) { _, item in
                        guard let item else { return }
                        photo = nil
                        Task {
                            // the server only takes PNG
                            guard let d = try? await item.loadTransferable(type: Data.self), let png = UIImage(data: d)?.pngData() else { return }
                            await put("icon", png, "icon.png")
                        }
                    }
                Toggle("In Dateien-App zeigen", isOn: $docs)
                Toggle("Ältere iOS erlauben", isOn: $minver)
                Toggle("Erweiterungen entfernen", isOn: $rmExt)
                if model.state?.status.jit == true { Toggle("JIT erlauben (für StikDebug)", isOn: $jit) }
                if model.state?.status.boost == true { Toggle("Mehr Speicher (Emulatoren, Spiele)", isOn: $boost) }
                Toggle("120 Hz (ProMotion)", isOn: $promotion)
                Toggle("Spielmodus", isOn: $gamemode)
                Toggle("Liquid Glass aus (alter Look)", isOn: $noglass)
                Toggle("Watch-App entfernen", isOn: $rmWatch)
                Toggle("Links in die App entfernen", isOn: $rmSchemes)
                Toggle("Tweaks auch in Erweiterungen", isOn: $injectExt)
                Picker("Erscheinungsbild", selection: $style) {
                    Text("Wie System").tag("")
                    Text("Hell").tag("Light")
                    Text("Dunkel").tag("Dark")
                }
                Toggle("PPQ-Schutz (Bundle-ID tarnen)", isOn: $ppq)
                if let b = app.device_bundle, !b.isEmpty { Text(b).font(.caption).foregroundStyle(.secondary) }
                Button("Tweak-Datei (.dylib/.deb) wählen") { pickTweak = true }
                    .fileImporter(isPresented: $pickTweak, allowedContentTypes: [.data]) { r in
                        guard case .success(let u) = r else { return }
                        let ok = u.startAccessingSecurityScopedResource()
                        defer { if ok { u.stopAccessingSecurityScopedResource() } }
                        guard let d = try? Data(contentsOf: u) else { return }
                        Task { await put("tweak", d, u.lastPathComponent) }
                    }
                Button("Speichern & neu signieren") {
                    if ppq != (app.opts?.ppq ?? false) { confirmPPQ = true } else { save(false) }
                }
                .confirmationDialog("Die Bundle-ID ändert sich: Die App installiert sich als neue App, ihre Daten sind weg.", isPresented: $confirmPPQ, titleVisibility: .visible) {
                    Button("Speichern & neu signieren", role: .destructive) { save(true) }
                }
            }
            if let family = model.state?.status.family, !family.isEmpty {
                Section("Sichtbar für Familie") {
                    Toggle("Alle", isOn: Binding(get: { forList.isEmpty }, set: { setFor($0 ? [] : family) }))
                    ForEach(family, id: \.self) { l in
                        Toggle(l, isOn: Binding(
                            get: { forList.isEmpty || forList.contains(l) },
                            set: { on in
                                // all on = everyone (empty); the last one stays on (empty would mean everyone)
                                var s = Set(forList.isEmpty ? family : forList)
                                if on { s.insert(l) } else if s.count > 1 { s.remove(l) }
                                setFor(s.count == family.count ? [] : family.filter(s.contains))
                            }))
                    }
                }
            }
            Section {
                if let p = app.prev, !p.isEmpty {
                    Button("Zurück zu \(p)") { Task { await model.perform(path + "/rollback", [String: String]()) } }
                }
                Button("Teilen-Link") { shareFor = ""; askShare = true }
                    .alert("Für wen?", isPresented: $askShare) {
                        TextField("leer = Modellname", text: $shareFor)
                        Button("Teilen") { Task { await share(shareFor) } }
                        Button("Abbrechen", role: .cancel) {}
                    } message: { Text("Der Name wird bei Apple als Gerätename eingetragen, wenn der Link ein iPhone anmeldet.") }
                    .sheet(item: $link) { l in
                        NavigationStack {
                            List {
                                Section { Text(l.url.absoluteString).font(.footnote).textSelection(.enabled) } footer: { Text("Der Link ist 24 Stunden gültig.") }
                                ShareLink("Teilen", item: l.url)
                                Section { QRCode(text: l.url.absoluteString).frame(maxWidth: .infinity) } footer: { Text("Zum Scannen für Familie und Freunde.") }
                            }
                            .navigationTitle("Teilen-Link")
                            .navigationBarTitleDisplayMode(.inline)
                        }
                        .presentationDetents([.medium, .large])
                    }
                Button("Duplizieren") { Task { await model.perform(path + "/duplicate", [String: String]()) } }
            }
        } else {
            Section { Text("Alte Version ohne Original – zum Anpassen neu laden.").foregroundStyle(.secondary) }
        }
        Section {
            Button("Löschen", role: .destructive) { confirmDelete = true }
                .confirmationDialog("„\(app.title)“ löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Löschen", role: .destructive) {
                        Task {
                            if await model.perform(path, [String: String](), method: "DELETE") != nil { dismiss() }
                        }
                    }
                }
        }
    }

    private func save(_ withPPQ: Bool) {
        var b = OptionsBody(from: app, name: name, renameBundle: renameBundle && name.trimmingCharacters(in: .whitespaces) != (app.opts?.name ?? ""))
        b.docs = docs; b.minver = minver; b.rm_ext = rmExt; b.jit = jit; b.boost = boost; b.ppq = withPPQ ? ppq : nil
        b.promotion = promotion; b.gamemode = gamemode; b.noglass = noglass; b.rm_watch = rmWatch; b.rm_schemes = rmSchemes; b.inject_ext = injectExt; b.style = style
        Task { await model.perform(path + "/options", b) }
    }

    private func setFor(_ l: [String]) {
        forList = l
        Task { await model.perform(path + "/for", ["for": l]) }
    }

    private func put(_ kind: String, _ data: Data, _ file: String) async {
        let n = file.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "x"
        do {
            let (code, resp) = try await Server.send("PUT", "\(path)/\(kind)?name=\(n)", body: data, type: "application/octet-stream")
            if let e = Server.failure(code, resp) { model.msg = e } else { await model.settle() }
        } catch { model.msg = "Server nicht erreichbar. Ist Tailscale an?" }
    }

    private func share(_ name: String) async {
        struct R: Decodable { var url: String }
        let n = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        do {
            let (code, d) = try await Server.send("POST", path + "/share", body: n.isEmpty ? Data("{}".utf8) : JSONEncoder().encode(["name": n]))
            if let e = Server.failure(code, d) { model.msg = e; return }
            if let r = try? JSONDecoder().decode(R.self, from: d), let u = URL(string: r.url) { link = SharedLink(url: u) }
        } catch { model.msg = "Server nicht erreichbar. Ist Tailscale an?" }
    }
}
