import AppIntents
import UIKit

/// "Updates suchen" is CheckUpdatesIntent (Shared/Intents.swift); these are the further Siri / Shortcuts actions.
struct ProfileStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Profil-Status"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await Server.get("/api/state", as: ServerState.self)
        guard let d = s.status.days else { return .result(dialog: IntentDialog(stringLiteral: "Kein Profil gefunden.")) }
        return .result(dialog: IntentDialog(stringLiteral: "Profil gilt noch \(d) \(d == 1 ? "Tag" : "Tage")"))
    }
}

struct AddSourceIntent: AppIntent {
    static let title: LocalizedStringResource = "Quelle hinzufügen"
    @Parameter(title: "Link") var url: URL

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let r = try await Server.addSources(url.absoluteString)
        return .result(dialog: IntentDialog(stringLiteral: r.text))
    }
}

struct ShowAppIntent: AppIntent {
    static let title: LocalizedStringResource = "App öffnen"
    @Parameter(title: "App") var app: LibraryApp

    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let u = URL(string: "signieren://app/\(app.id)") else { throw URLError(.badURL) }
        await UIApplication.shared.open(u)
        return .result()
    }
}
