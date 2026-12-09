import AppIntents
import WidgetKit

/// Widget buttons and the Control Center control call the server directly (runs in the widget process).
struct CheckUpdatesIntent: AppIntent {
    static let title: LocalizedStringResource = "Updates suchen"
    func perform() async throws -> some IntentResult {
        try await Server.post("/api/updates")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct ResignAllIntent: AppIntent {
    static let title: LocalizedStringResource = "Alles neu signieren"
    func perform() async throws -> some IntentResult {
        try await Server.post("/api/resign-all")
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
