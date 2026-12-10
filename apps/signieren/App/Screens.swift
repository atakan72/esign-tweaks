import SwiftUI

/// Tweaks that every newly added app gets automatically (server: /api/defaults).
struct DefaultsView: View {
    struct Defaults: Codable { var tweaks: [String] }
    @State private var catalog: [Tweak] = []
    @State private var selected: [String] = []
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            Section {
                ForEach(catalog.filter { $0.param == nil }) { t in
                    Toggle(isOn: Binding(get: { selected.contains(t.id) }, set: { set(t.id, $0) })) {
                        VStack(alignment: .leading) {
                            Text(t.name)
                            Text(t.desc).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: { Text("Neue Apps bekommen diese Tweaks automatisch.") }
        }
        .navigationTitle("Standard-Tweaks")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            catalog = try await Server.get("/api/tweaks", as: [Tweak].self)
            selected = try await Server.get("/api/defaults", as: Defaults.self).tweaks
            error = nil
        } catch { self.error = "Server nicht erreichbar." }
    }

    private func set(_ id: String, _ on: Bool) {
        selected.removeAll { $0 == id }
        if on { selected.append(id) }  // ids with a param are not shown here but stay in the list untouched
        Task {
            do {
                let (code, _) = try await Server.postJSON("/api/defaults", Defaults(tweaks: selected))
                error = (200..<300).contains(code) ? nil : "Speichern fehlgeschlagen."
            } catch { self.error = "Speichern fehlgeschlagen." }
        }
    }
}

struct HistoryView: View {
    struct Item: Decodable, Identifiable {
        var t: Double
        var title: String
        var state: String
        var error: String?
        var id: String { "\(t)\(title)" }
    }
    struct Page: Decodable { var items: [Item] }
    var running: [Job]  // jobs that are running now (Apps tab sheet)
    init(running: [Job] = []) { self.running = running }
    @State private var items: [Item] = []
    @State private var failed = false

    var body: some View {
        List {
            if !running.isEmpty {
                Section("Läuft") {
                    ForEach(running) { j in Label("\(j.title): \(j.progress ?? j.state)", systemImage: "arrow.triangle.2.circlepath") }
                }
            }
            if failed { Text("Server nicht erreichbar.").foregroundStyle(.red) }
            ForEach(items) { i in
                let bad = i.state == "fehler"
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(i.title).font(.headline)
                        Spacer()
                        Text(Self.rel.localizedString(for: Date(timeIntervalSince1970: i.t), relativeTo: .now)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(bad ? (i.error ?? "Fehler") : "Fertig").font(.caption).foregroundStyle(bad ? .red : .green)
                }
            }
        }
        .navigationTitle("Verlauf")
        .refreshable { await load() }
        .task { await load() }
    }

    private static let rel: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        return f
    }()

    private func load() async {
        do { items = try await Server.get("/api/history", as: Page.self).items; failed = false } catch { failed = true }
    }
}

struct NightHelpView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section("So geht's") {
                Text("1. Kurzbefehle öffnen › Automation › Neue Automation › Privat.")
                Text("2. Auslöser „Ladegerät“ › „Ist angeschlossen“ wählen.")
                Text("3. Aktion hinzufügen: „Updates suchen“ (Signieren).")
                Text("4. Auf „Sofort ausführen“ stellen und „Beim Ausführen benachrichtigen“ ausschalten.")
            }
            Section {
                Text("So sucht das iPhone nachts am Ladegerät automatisch nach Updates.").font(.footnote).foregroundStyle(.secondary)
                Button("Kurzbefehle öffnen") { if let u = URL(string: "shortcuts://") { openURL(u) } }
            }
        }
        .navigationTitle("Nachts automatisch")
    }
}
