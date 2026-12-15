import SwiftUI
import UniformTypeIdentifiers

// MARK: Quellen

func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

extension View {
    /// Keyboard never traps the user: "Fertig" above the keys, drag to dismiss.
    func keyboardDone() -> some View {
        scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Fertig") { hideKeyboard() } } }
    }
}

struct SourceApp: Codable, Identifiable {
    var name: String
    var bundle: String
    var dev: String?
    var subtitle: String?
    var icon: String?
    var version: String?
    var size: Double?
    var url: String?
    var date: String?  // newest versionDate (ISO), when the source gives one
    var versionDate: String?
    var desc: String?
    var id: String { bundle }
}

struct Source: Codable, Identifiable {
    var url: String
    var name: String
    var apps: [SourceApp]
    var error: String?
    var id: String { url }
}

struct SourcesResponse: Codable { var sources: [Source]; var urls: [String] }

struct SourcesView: View {
    @ObservedObject var model: Model
    @State private var data: SourcesResponse?
    @State private var query = ""
    @State private var chip = ""
    @AppStorage("sourceSort") private var sort = "new"
    @State private var limit = 40
    @State private var newText = ""
    @State private var removing: String?
    @State private var busy: Set<String> = []
    @State private var loading = false
    @State private var expanded = Set<String>()

    private struct Row: Identifiable { let s: Source; let a: SourceApp; var id: String { s.url + a.bundle } }

    private var computedRows: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = (data?.sources ?? []).filter { chip.isEmpty || $0.url == chip }.flatMap { s in
            s.apps.filter { q.isEmpty || "\($0.name) \($0.subtitle ?? "") \($0.dev ?? "") \($0.desc ?? "")".lowercased().contains(q) }.map { Row(s: s, a: $0) }
        }
        if sort == "az" { return all.sorted { $0.a.name.localizedCompare($1.a.name) == .orderedAscending } }
        // newest first by ISO versionDate; apps without a date go last
        return all.sorted { x, y in
            let a = x.a.date ?? x.a.versionDate ?? "", b = y.a.date ?? y.a.versionDate ?? ""
            return a.isEmpty != b.isEmpty ? !a.isEmpty : a > b
        }
    }

    var body: some View {
        let rows = computedRows  // once per body
        NavigationStack {
            List {
                OfflineHint(model: model)
                if let u = model.uploadText {
                    VStack(alignment: .leading) {
                        Text(u)
                        if let p = model.progress, p < 1 { ProgressView(value: p) } else if model.progress != nil { ProgressView() }
                    }
                }
                Section {
                    Picker("Quelle", selection: $chip) {
                        Text("Alle").tag("")
                        ForEach((data?.sources ?? []).filter { !$0.apps.isEmpty }) { Text($0.name).tag($0.url) }
                    }
                }
                Section("Apps (\(rows.count))") {
                    Picker("Sortierung", selection: $sort) { Text("Neueste").tag("new"); Text("A–Z").tag("az") }.pickerStyle(.segmented)
                    if loading && data == nil { ProgressView() }
                    let have = Set((model.state?.apps ?? []).compactMap(\.orig))
                    ForEach(rows.prefix(limit)) { row in
                        let s = row.s, a = row.a
                        HStack(spacing: 12) {
                            AsyncImage(url: a.icon.flatMap { URL(string: $0) }) { $0.resizable() } placeholder: {
                                Text(String(a.name.prefix(1))).font(.title3.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.3))
                            }.frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 10))
                            VStack(alignment: .leading) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(a.name).font(.headline).lineLimit(1)
                                    if let v = a.version, !v.isEmpty { Text(v).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                                }
                                if let d = a.desc, !d.isEmpty {
                                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(expanded.contains(a.bundle) ? nil : 2)
                                        .onTapGesture { if !expanded.insert(a.bundle).inserted { expanded.remove(a.bundle) } }
                                }
                            }
                            Spacer()
                            VStack(spacing: 4) {
                                if have.contains(a.bundle) {
                                    Text("Geladen").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button(busy.contains(a.bundle) ? "…" : "Laden") { install(s, a) }
                                        .buttonStyle(.borderedProminent).controlSize(.regular).disabled(busy.contains(a.bundle))
                                        .accessibilityLabel("\(a.name) laden")
                                }
                                if (a.size ?? 0) > 0 { Text("\(Int((a.size ?? 0) / 1_048_576)) MB").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if !have.contains(a.bundle) && !busy.contains(a.bundle) { Button("Laden") { install(s, a) }.tint(.blue) }
                        }
                        .contextMenu {
                            if !have.contains(a.bundle) && !busy.contains(a.bundle) { Button("Laden", systemImage: "arrow.down.circle") { install(s, a) } }
                            Button("Bundle-ID kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.bundle }
                            if let u = a.url { Button("Download-Link kopieren", systemImage: "link") { UIPasteboard.general.string = u } }
                        }
                        .onAppear { if row.id == rows.prefix(limit).last?.id && rows.count > limit { limit += 40 } }  // loads more while scrolling
                    }
                    if data != nil && rows.isEmpty {
                        if query.isEmpty { Text("Keine Apps in den Quellen – unten eine Quelle hinzufügen.").foregroundStyle(.secondary) }
                        else { ContentUnavailableView.search(text: query) }
                    }
                }
                Section("Quellen verwalten") {
                    TextField("https://… (eine oder mehrere Quellen, je Zeile eine)", text: $newText, axis: .vertical)
                        .lineLimit(2...6).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    PasteRow(text: $newText)
                    Button("Hinzufügen") { Task { await add() } }.disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    ForEach(data?.urls ?? [], id: \.self) { u in
                        let s = data?.sources.first { $0.url == u }
                        VStack(alignment: .leading) {
                            Text(s?.name ?? u).lineLimit(1)
                            if s?.error != nil { Text("nicht erreichbar").font(.caption).foregroundStyle(.red) }
                            else { Text("\(s?.apps.count ?? 0) Apps").font(.caption).foregroundStyle(.secondary) }
                        }
                        .swipeActions { Button("Entfernen", role: .destructive) { removing = u } }
                    }
                }
            }
            .navigationTitle("Quellen")
            .keyboardDone()
            .toolbar { JobsButton(m: model) }
            .searchable(text: $query, prompt: "Apps suchen")
            .onChange(of: query) { limit = 40 }
            .onChange(of: chip) { limit = 40 }
            .confirmationDialog("Quelle entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                Button("Entfernen", role: .destructive) {
                    if let u = removing { Task { await model.perform("/api/sources", ["remove": u]); await reload(true) } }
                }
            }
            .refreshable { await reload(true) }
            .task { if data == nil { await reload(false) } }
        }
    }

    private func reload(_ refresh: Bool) async {
        loading = true
        defer { loading = false }
        if await Server.reachable() {
            do { data = try await Server.get("/api/sources" + (refresh ? "?refresh" : ""), as: SourcesResponse.self); data.map(OfflineSources.cache); return }
            catch {}
        }
        // offline: the cached list, or the sources read directly from the phone
        if !refresh, let c = OfflineSources.cached() { data = c; return }
        if let lib = OfflineLibrary.load() { data = await OfflineSources.browse(lib) }
        if data == nil || data?.sources.allSatisfy({ $0.apps.isEmpty }) == true { data = OfflineSources.cached() ?? data }
        if data == nil { model.msg = "Quellen konnten nicht geladen werden." }
    }

    private func install(_ s: Source, _ a: SourceApp) {
        busy.insert(a.bundle)
        Task {
            await model.installSource(s, a)
            busy.remove(a.bundle)
        }
    }

    private func add() async {
        hideKeyboard()
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let r = try await Server.addSources(text)
            if r.ok { newText = "" }
            model.msg = r.text
            await reload(true)
        } catch { model.msg = "Server nicht erreichbar. Ist Tailscale an?" }
    }
}

// MARK: Hochladen

struct UploadView: View {
    @ObservedObject var model: Model
    @State private var pick = false
    @State private var link = ""
    @State private var repo = ""

    private func loadLink() {
        hideKeyboard()
        let u = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return }
        Task { await model.fetchLink(u); link = "" }
    }

    private func build() {
        hideKeyboard()
        let u = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return }
        Task { if await model.perform("/api/build", ["repo": u]) != nil { repo = "" } }
    }

    var body: some View {
        NavigationStack {
            List {
                OfflineHint(model: model)
                if let u = model.uploadText {
                    VStack(alignment: .leading) {
                        Text(u)
                        if let p = model.progress, p < 1 { ProgressView(value: p) } else if model.progress != nil { ProgressView() }
                    }
                }
                Section {
                    Button("IPA auswählen", systemImage: "square.and.arrow.up") { pick = true }
                } footer: { Text("Wird signiert und landet in „Apps“.") }
                Section {
                    TextField("https://…/App.ipa", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .submitLabel(.go).onSubmit(loadLink)
                    PasteRow(text: $link)
                    Button("Laden") { loadLink() }.disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Oder per Link") } footer: { Text("Der Server lädt die Datei selbst, das spart das Hochladen vom Handy.") }
                Section {
                    TextField("https://github.com/…/…", text: $repo).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .submitLabel(.go).onSubmit(build)
                    Button("Bauen") { build() }.disabled(repo.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Aus Quellcode bauen") } footer: { Text("GitHub baut die App (10–40 Min.), danach landet sie in „Apps“. Klappt bei normalen Xcode-Projekten.") }
            }
            .navigationTitle("Hochladen")
            .keyboardDone()
            .toolbar { JobsButton(m: model) }
            .fileImporter(isPresented: $pick, allowedContentTypes: [.data]) { r in
                if case .success(let u) = r { Task { await model.upload(u) } }
            }
        }
    }
}

// MARK: Gerät

enum Route: Hashable { case defaults, history, night, catalog }

struct DeviceView: View {
    @ObservedObject var model: Model
    @Environment(\.openURL) private var openURL
    @State private var confirmAll = false
    @State private var confirmResign = false
    @State private var tick = 0
    @AppStorage("faceid") private var faceID = false

    var body: some View {
        NavigationStack {
            List {
                if let s = model.state?.status {
                    Section("Profil") {
                        LabeledContent("Team", value: s.team ?? "–")
                        LabeledContent("Profil", value: s.profile ?? "–")
                        LabeledContent("Gültig bis") {
                            Text(s.expires ?? "–").foregroundStyle((s.days ?? 99) > 30 ? .green : .orange)
                        }
                        if let d = s.days { LabeledContent("Tage übrig", value: "\(d)") }
                        LabeledContent("Geräte im Profil", value: "\(s.devices ?? 0)")
                        LabeledContent("Automatik", value: s.auto == true ? "aktiv" : "aus")
                    }
                    Section("Geräte") {
                        Button("Dieses Gerät hinzufügen") { if let u = Server.url("/udid.mobileconfig") { openURL(u) } }
                        let u = s.udids ?? []
                        Text(u.isEmpty ? "Noch kein Gerät ausgelesen." : u.joined(separator: "\n")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                DevicesSection(model: model, tick: tick)
                ServerSections(tick: tick)
                if let s = model.state?.status {
                    Section {
                        Toggle("PPQ-Schutz für neue Apps", isOn: Binding(get: { s.ppq_default ?? false }, set: { v in Task { await model.perform("/api/settings", ["ppq": v]) } }))
                    } header: { Text("Schutz") } footer: { Text("Hängt an die Bundle-ID jeder neuen App eine zufällige, feste Zeichenkette, damit sie keiner App-Store-App gleicht.") }
                }
                OfflineSection(model: model)
                Section("Sicherheit") {
                    Toggle("App mit Face ID sperren", isOn: $faceID)
                }
                Section("Mitteilungen") {
                    Button("Testmitteilung senden") { Task { await testPush() } }
                }
                Section("Neues iPhone") {
                    Button("Alles installieren") { confirmAll = true }
                }
                Section {
                    NavigationLink("Tweak-Katalog", value: Route.catalog)
                    NavigationLink("Standard-Tweaks", value: Route.defaults)
                    NavigationLink("Verlauf", value: Route.history)
                    NavigationLink("Nachts automatisch", value: Route.night)
                }
                Section("Zertifikat") {
                    Button("Zertifikat für Feather (ZIP)") { if let u = Server.url("/files/feather-cert.zip") { openURL(u) } }
                    Button("Quell-Link für Feather kopieren") { UIPasteboard.general.string = Server.url("/source.json")?.absoluteString; model.msg = "Link kopiert" }
                    Button("Alle Apps neu signieren") { confirmResign = true }
                }
            }
            .navigationTitle("Gerät")
            .keyboardDone()
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .defaults: DefaultsView()
                case .history: HistoryView()
                case .night: NightHelpView()
                case .catalog: TweakCatalogView(model: model)
                }
            }
            .alert("Alles installieren?", isPresented: $confirmAll) {
                Button("Installieren") { Task { await model.installAll() } }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Für jede App kommt eine Mitteilung mit Installieren-Knopf.") }
            .confirmationDialog("Alle Apps neu signieren?", isPresented: $confirmResign, titleVisibility: .visible) {
                Button("Neu signieren") { Task { await model.run("/api/resign-all") } }
            }
            .refreshable { tick += 1; await model.load() }
        }
    }

    private func testPush() async {
        struct R: Decodable { var sent: Bool }
        guard let (code, d) = try? await Server.postJSON("/api/push/test", [String: String]()) else { model.msg = "Server nicht erreichbar. Ist Tailscale an?"; return }
        if let e = Server.failure(code, d) { model.msg = e; return }
        model.msg = (try? JSONDecoder().decode(R.self, from: d))?.sent == true ? "Testmitteilung gesendet" : "Noch kein Gerät für Mitteilungen"
    }
}
