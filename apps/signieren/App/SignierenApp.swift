import ActivityKit
import CoreLocation
import SwiftUI

@main
struct SignierenApp: App {
    private let location = CLLocationManager()

    init() {
        location.requestWhenInUseAuthorization()  // the widget may only read the location once the app has it
        Task { for await t in Activity<JobAttributes>.pushToStartTokenUpdates { try? await Server.post("/api/la", ["kind": "start", "token": t.hex]) } }
        Task {
            for await activity in Activity<JobAttributes>.activityUpdates {
                Task { for await t in activity.pushTokenUpdates { try? await Server.post("/api/la", ["kind": "update", "token": t.hex]) } }
            }
        }
    }

    var body: some Scene {
        WindowGroup { ContentView().preferredColorScheme(.dark) }
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

struct AppItem: Decodable, Identifiable {
    var id: String
    var title: String
    var version: String
    var icon: String
    var install: String
    var update: Bool
}

struct Job: Decodable, Identifiable {
    var id: String
    var title: String
    var state: String
}

struct State: Decodable {
    struct Status: Decodable { var days: Int?; var expires: String }
    var apps: [AppItem]
    var status: Status
}

@MainActor
final class Model: ObservableObject {
    @Published var state: State?
    @Published var jobs: [Job] = []
    @Published var error: String?

    func load() async {
        guard Server.base != nil else { error = "Diese App muss über deinen Signier-Server installiert werden."; return }
        do {
            state = try await Server.get("/api/state", as: State.self)
            jobs = try await Server.get("/api/jobs", as: [Job].self)
            error = nil
        } catch {
            self.error = "Server nicht erreichbar. Ist Tailscale an?"
        }
    }

    func run(_ path: String) async {
        _ = try? await Server.post(path)
        repeat {
            await load()
            try? await Task.sleep(for: .seconds(2))
        } while jobs.contains { $0.state == "läuft" }
    }
}

struct ContentView: View {
    @StateObject private var m = Model()
    @Environment(\.openURL) private var openURL
    private let grid = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Apps").font(.largeTitle.bold())
                    Spacer()
                    Text("\(m.state?.apps.count ?? 0) Apps").foregroundStyle(.secondary)
                }
                if let e = m.error { Text(e).padding().frame(maxWidth: .infinity, alignment: .leading).background(.red.opacity(0.18), in: .rect(cornerRadius: 14)) }
                if let d = m.state?.status.days, d <= 30 {
                    Text("Profil läuft in \(d) Tagen ab (\(m.state!.status.expires)).").padding()
                        .frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.2), in: .rect(cornerRadius: 14))
                }
                HStack {
                    Button("Updates suchen") { Task { await m.run("/api/updates") } }
                    Button("Alle neu signieren") { Task { await m.run("/api/resign-all") } }
                }.buttonStyle(.bordered).tint(.white)
                ForEach(m.jobs) { j in
                    Label("\(j.title): \(j.state)", systemImage: j.state == "läuft" ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: grid, spacing: 12) {
                    ForEach(m.state?.apps ?? []) { a in tile(a) }
                }
                Text("Safari: Einstellungen › Apps › Safari › Erweiterungen › Tracker-Blocker / Dunkelmodus einschalten.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("Apple Weather", destination: URL(string: "https://weatherkit.apple.com/legal-attribution.html")!)
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }
        .background(Color(red: 0.043, green: 0.043, blue: 0.047))
        .refreshable { await m.load() }
        .task { await m.load() }
    }

    private func tile(_ a: AppItem) -> some View {
        VStack(spacing: 8) {
            AsyncImage(url: a.icon.isEmpty ? nil : URL(string: a.icon, relativeTo: Server.base)) { img in img.resizable() } placeholder: {
                Text(String(a.title.prefix(1))).font(.title.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.3))
            }
            .frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 15))
            Text(a.title).font(.headline).lineLimit(1)
            Text(a.update ? "Update \(a.version)" : a.version).font(.caption).foregroundStyle(a.update ? .green : .secondary)
            Button("Installieren") { if let u = URL(string: a.install) { openURL(u) } }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).controlSize(.small)
        }
        .padding(14).frame(maxWidth: .infinity)
        .background(Color(red: 0.11, green: 0.11, blue: 0.118), in: .rect(cornerRadius: 22))
    }
}
