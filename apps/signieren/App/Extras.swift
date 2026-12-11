import BackgroundTasks
import CoreImage.CIFilterBuiltins
import CoreSpotlight
import LocalAuthentication
import SwiftUI
import UserNotifications
import WidgetKit

func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

// MARK: state cache, badge, Spotlight

enum Extras {
    private static let cacheFile = URL.cachesDirectory.appending(path: "state.json")
    private static var lastSig = ""

    /// GET /api/state; the raw answer is kept on disk for offline use.
    static func fetchState() async throws -> ServerState {
        let (code, data) = try await Server.send("GET", "/api/state", timeout: 8)
        guard (200..<300).contains(code) else { throw URLError(.badServerResponse) }
        let s = try JSONDecoder().decode(ServerState.self, from: data)
        try? data.write(to: cacheFile)
        return s
    }

    static func cachedState() -> ServerState? {
        (try? Data(contentsOf: cacheFile)).flatMap { try? JSONDecoder().decode(ServerState.self, from: $0) }
    }

    /// App icon badge = apps with an update; Spotlight index of the library. Only when the list changed.
    static func afterLoad(_ apps: [AppItem]) async {
        let sig = apps.map { "\($0.id)\($0.version)\($0.update)" }.joined()
        guard sig != lastSig else { return }
        lastSig = sig
        try? await UNUserNotificationCenter.current().setBadgeCount(apps.filter(\.update).count)
        let items = apps.map { a -> CSSearchableItem in
            let s = CSSearchableItemAttributeSet(contentType: .content)
            s.title = a.title
            s.contentDescription = "Version \(a.version)"
            return CSSearchableItem(uniqueIdentifier: a.id, domainIdentifier: "apps", attributeSet: s)
        }
        let idx = CSSearchableIndex.default()
        try? await idx.deleteAllSearchableItems()
        try? await idx.indexSearchableItems(items)
    }
}

/// Hourly-ish refresh of badge, Spotlight and widgets while the app is closed.
enum Background {
    static let id = "com.atakan.signieren.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            schedule()
            let work = Task {
                if let s = try? await Extras.fetchState() { await Extras.afterLoad(s.apps) } else { await Offline.notifyUpdates() }
                WidgetCenter.shared.reloadAllTimelines()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = .now + 3600
        try? BGTaskScheduler.shared.submit(r)
    }
}

// MARK: deep links, Spotlight taps, haptics

extension Model {
    func open(_ id: String) { tab = "apps"; path = [id] }

    /// signieren://app/<id>, signieren://tab/<apps|quellen|hochladen|geraet>, signieren://add?url=<url>
    func handle(_ u: URL) {
        guard u.scheme == "signieren" else { return }
        let arg = u.pathComponents.dropFirst().first ?? ""
        switch u.host {
        case "app": open(arg)
        case "tab": if ["apps", "quellen", "hochladen", "geraet"].contains(arg) { tab = arg }
        case "pair":
            let t = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "t" }?.value ?? ""
            guard OfflineKit.validToken(t) else { msg = "Ungültiger Kopplungscode."; return }
            pairToken = t  // any web page can open this link: ask first
        case "add":
            let v = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
            if let v, ["http", "https"].contains(URL(string: v)?.scheme) { addURL = v }
        default: break
        }
    }

    /// Tests the token with one kit fetch; stored only when that works.
    func pair(_ t: String) async {
        do { try await OfflineKit.fetch(trying: t); msg = "Gekoppelt" }
        catch { msg = (error as? OfflineError)?.errorDescription ?? "Server nicht erreichbar. Ist Tailscale an?" }
    }

    func addLink(_ url: String, asSource: Bool) async {
        if asSource {
            do { msg = try await Server.addSources(url).text } catch { msg = "Server nicht erreichbar. Ist Tailscale an?" }
        } else {
            await fetchLink(url)
        }
    }
}

struct DeepLinks: ViewModifier {
    @ObservedObject var m: Model

    func body(content: Content) -> some View {
        content
            .onOpenURL { m.handle($0) }
            .onContinueUserActivity(CSSearchableItemActionType) { a in
                if let id = a.userInfo?[CSSearchableItemActivityIdentifier] as? String { m.open(id) }
            }
            .confirmationDialog("Link hinzufügen", isPresented: Binding(get: { m.addURL != nil }, set: { if !$0 { m.addURL = nil } }),
                                titleVisibility: .visible, presenting: m.addURL) { u in
                Button("Als Quelle hinzufügen") { Task { await m.addLink(u, asSource: true) } }
                Button("Als App laden") { Task { await m.addLink(u, asSource: false) } }
            } message: { Text($0) }
            .confirmationDialog("Mit diesem Server koppeln?", isPresented: Binding(get: { m.pairToken != nil }, set: { if !$0 { m.pairToken = nil } }),
                                titleVisibility: .visible, presenting: m.pairToken) { t in
                Button("Koppeln") { Task { await m.pair(t) } }
                Button("Abbrechen", role: .cancel) {}
            }
            .sensoryFeedback(trigger: m.done) { _, _ in m.failed ? .error : .success }
    }
}

// MARK: small views

struct OfflineBanner: View {
    @ObservedObject var model: Model
    private let tailscale = URL(string: "tailscale://")!

    var body: some View {
        if let e = model.error {
            if model.offline {
                VStack(alignment: .leading, spacing: 8) {
                    if OfflineKit.expires != nil {
                        Label("Server offline – signiert auf dem iPhone", systemImage: "airplane").foregroundStyle(.orange)
                    } else {
                        Label("Server nicht erreichbar – ist Tailscale an?", systemImage: "wifi.slash").foregroundStyle(.orange)
                    }
                    if model.state != nil { Text("Zuletzt geladene Daten.").font(.caption).foregroundStyle(.secondary) }
                    if UIApplication.shared.canOpenURL(tailscale) {
                        Button("Tailscale öffnen") { UIApplication.shared.open(tailscale) }.buttonStyle(.borderless)
                    }
                    Button("Erneut versuchen", systemImage: "arrow.clockwise") { Task { await model.load() } }.buttonStyle(.borderless)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(e).foregroundStyle(.red)
                    Button("Erneut versuchen", systemImage: "arrow.clockwise") { Task { await model.load() } }.buttonStyle(.borderless)
                }
            }
        }
    }
}

/// Fills the field from the clipboard without the paste prompt.
struct PasteRow: View {
    @Binding var text: String
    var body: some View {
        PasteButton(payloadType: String.self) { if let s = $0.first { text = s } }
    }
}

struct QRCode: View {
    let text: String
    var body: some View {
        if let img = make() { Image(uiImage: img).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200) }
    }

    private func make() -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let out = f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// App sheet: version, size, update pause, "what's new".
struct AppExtras: View {
    let app: AppItem
    @ObservedObject var model: Model

    var body: some View {
        Section {
            LabeledContent("Version", value: app.version)
            if let s = app.size, s > 0 { LabeledContent("Größe", value: bytes(s)) }
            Toggle("Automatische Updates", isOn: Binding(
                get: { app.pause != true },
                set: { on in Task { await model.perform("/api/apps/\(app.id)/pause", ["pause": !on]) } }))
        } footer: { Text("Aus: Für diese App wird nicht mehr nach Updates gesucht.") }
        if let n = app.notes, !n.isEmpty { Section("Was ist neu") { Text(n) } }
    }
}

// MARK: Gerät: server card + statistics

struct ServerSections: View {
    let tick: Int
    private struct Health: Decodable { var uptime: Int; var disk_free: Int; var disk_total: Int; var library: Int; var apps: Int }
    @State private var health: Health?
    @State private var failed = false
    @State private var stats: (week: Int, failed: Int, checks: Int)?

    var body: some View {
        Group {
            Section("Server") {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(health != nil ? .green : (failed ? .red : .gray)).frame(width: 10, height: 10)
                        Text(health != nil ? "online" : (failed ? "offline" : "…"))
                    }
                }
                if let h = health {
                    LabeledContent("Läuft seit", value: Self.age(h.uptime))
                    LabeledContent("Freier Speicher", value: "\(bytes(h.disk_free)) von \(bytes(h.disk_total))")
                    LabeledContent("Bibliothek", value: "\(bytes(h.library)) · \(h.apps) Apps")
                }
            }
            if let s = stats {
                Section("Statistik") {
                    LabeledContent("Aufträge (7 Tage)", value: "\(s.week)")
                    LabeledContent("Fehlgeschlagen (7 Tage)", value: "\(s.failed)")
                    LabeledContent("Update-Suchen (30 Tage)", value: "\(s.checks)")
                }
            }
        }
        .task(id: tick) { await load() }
    }

    private func load() async {
        health = try? await Server.get("/api/health", as: Health.self)
        failed = health == nil
        guard let p = try? await Server.get("/api/history", as: HistoryView.Page.self) else { return }
        let now = Date().timeIntervalSince1970
        let week = p.items.filter { $0.t > now - 7 * 86400 }
        stats = (week.count, week.filter { $0.state == "fehler" }.count,
                 p.items.filter { $0.t > now - 30 * 86400 && $0.title.hasPrefix("Suche Updates") }.count)
    }

    private static func age(_ s: Int) -> String {
        let f = DateComponentsFormatter()
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "de_DE")
        f.calendar = cal
        f.unitsStyle = .abbreviated
        f.allowedUnits = [.day, .hour, .minute]
        f.maximumUnitCount = 1
        return f.string(from: TimeInterval(s)) ?? "–"
    }
}

// MARK: tweak catalog

struct TweakCatalogView: View {
    @ObservedObject var model: Model
    @State private var tweaks: [Tweak] = []
    @State private var picking: Tweak?
    @State private var pending: Pending?
    @State private var value = ""

    private struct Pending: Identifiable { let id = UUID(); let t: Tweak; let app: AppItem }

    var body: some View {
        List(tweaks) { t in
            Button { picking = t } label: {
                VStack(alignment: .leading) {
                    Text(t.name)
                    Text(t.desc).font(.caption).foregroundStyle(.secondary)
                }
            }.foregroundStyle(.primary)
        }
        .navigationTitle("Tweak-Katalog")
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $picking) { t in
            NavigationStack {
                List((model.state?.apps ?? []).filter { $0.resignable == true }) { a in
                    Button(a.title) { picking = nil; choose(t, a) }.foregroundStyle(.primary)
                }
                .navigationTitle("Zu App hinzufügen…")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Abbrechen") { picking = nil } }
            }
            .presentationDetents([.medium, .large])
        }
        .alert(pending?.t.param ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            TextField("Wert", text: $value)
            Button("Hinzufügen") { if let p = pending { send(p.t, p.app, value) } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func load() async { tweaks = (try? await Server.get("/api/tweaks", as: [Tweak].self)) ?? tweaks }

    private func choose(_ t: Tweak, _ a: AppItem) {
        if t.param != nil { value = ""; pending = Pending(t: t, app: a) } else { send(t, a, nil) }
    }

    private func send(_ t: Tweak, _ a: AppItem, _ param: String?) {
        var body = ["id": t.id]
        if let param { body["param"] = param }
        Task { await model.perform("/api/apps/\(a.id)/tweak-add", body) }
    }
}

// MARK: Face ID lock

struct AppLock: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @AppStorage("faceid") private var enabled = false
    @State private var locked = UserDefaults.standard.bool(forKey: "faceid")
    @State private var authing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if enabled && (locked || phase != .active) {
                    Rectangle().fill(.ultraThickMaterial).ignoresSafeArea().overlay {
                        if locked {
                            VStack(spacing: 12) {
                                Image(systemName: "faceid").font(.largeTitle)
                                Button("Entsperren") { Task { await unlock() } }.buttonStyle(.borderedProminent)
                            }
                        }
                    }
                }
            }
            .onChange(of: phase) { _, p in
                if p == .background && enabled { locked = true }
                if p == .active && locked && enabled { Task { await unlock() } }
            }
            .task { if locked && enabled { await unlock() } }
    }

    private func unlock() async {
        guard !authing else { return }
        authing = true
        defer { authing = false }
        let c = LAContext()
        var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else { locked = false; return }  // no passcode set: nothing to ask
        if (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Signieren entsperren")) == true { locked = false }
    }
}
