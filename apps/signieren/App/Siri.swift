import AppIntents
import Foundation
import UIKit

/// An app of the server library, addressable by name ("Installiere Mastodon mit Signieren").
struct LibraryApp: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let defaultQuery = LibraryAppQuery()
    var id: String
    var title: String
    var install: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct LibraryAppQuery: EntityStringQuery {
    private struct Lite: Decodable { var id: String; var title: String; var install: String }
    private struct State: Decodable { var apps: [Lite] }

    private func all() async throws -> [LibraryApp] {
        try await Server.get("/api/state", as: State.self).apps.map { LibraryApp(id: $0.id, title: $0.title, install: $0.install) }
    }
    func entities(for identifiers: [String]) async throws -> [LibraryApp] { try await all().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [LibraryApp] {
        try await all().filter { $0.title.localizedCaseInsensitiveContains(string) }
    }
    func suggestedEntities() async throws -> [LibraryApp] { try await all() }
}

struct NewsIntent: AppIntent {
    static let title: LocalizedStringResource = "Was gibt's Neues"
    private struct News: Decodable { var text: String }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let n = try await Server.get("/api/news", as: News.self)
        return .result(dialog: IntentDialog(stringLiteral: n.text))
    }
}

struct InstallAppIntent: AppIntent {
    static let title: LocalizedStringResource = "App installieren"
    @Parameter(title: "App") var app: LibraryApp

    static let openAppWhenRun = true  // OpenURLIntent needs iOS 18, the target is 17.2

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let u = URL(string: app.install) else { throw URLError(.badURL) }
        await UIApplication.shared.open(u)
        return .result()
    }
}
