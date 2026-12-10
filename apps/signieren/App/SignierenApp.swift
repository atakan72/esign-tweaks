import ActivityKit
import AppIntents
import CoreLocation
import SwiftUI
import UserNotifications

@main
struct SignierenApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let location = CLLocationManager()

    init() {
        location.requestWhenInUseAuthorization()  // the widget may only read the location once the app has it
        Task { for await t in Activity<JobAttributes>.pushToStartTokenUpdates { try? await Server.post("/api/la", ["kind": "start", "token": t.hex]) } }
        // activities that already exist at launch, then every new one: report the update token as early as possible
        for activity in Activity<JobAttributes>.activities { Self.observeToken(activity) }
        Task { for await activity in Activity<JobAttributes>.activityUpdates { Self.observeToken(activity) } }
    }

    private static func observeToken(_ activity: Activity<JobAttributes>) {
        Task { for await t in activity.pushTokenUpdates { try? await Server.post("/api/la", ["kind": "update", "token": t.hex]) } }
    }

    /// The server ends activities by push; if that never arrived and nothing runs any more, end them here.
    private static func endStaleActivities() async {
        guard let s = try? await Server.get("/api/state", as: ServerState.self),
              !(s.jobs ?? []).contains(where: { $0.state == "läuft" }) else { return }
        for a in Activity<JobAttributes>.activities {
            let done = JobAttributes.ContentState(title: a.content.state.title, state: "fertig")
            await a.end(ActivityContent(state: done, staleDate: nil), dismissalPolicy: .immediate)
        }
    }

    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { ContentView().preferredColorScheme(.dark).modifier(AppLock()) }
            .onChange(of: phase) { _, p in
                if p == .active { Task { await Self.endStaleActivities() } }
                if p == .background { Background.schedule() }
            }
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Siri / Shortcuts / Spotlight entries without any setup.
struct SignierenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckUpdatesIntent(), phrases: ["Suche Updates mit \(.applicationName)", "Updates suchen mit \(.applicationName)"],
                    shortTitle: "Updates suchen", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: ResignAllIntent(), phrases: ["Signiere alles neu mit \(.applicationName)", "Alles neu signieren mit \(.applicationName)"],
                    shortTitle: "Alles neu signieren", systemImageName: "signature")
        AppShortcut(intent: InstallAppIntent(), phrases: ["Installiere \(\.$app) mit \(.applicationName)"],
                    shortTitle: "App installieren", systemImageName: "arrow.down.app")
        AppShortcut(intent: NewsIntent(), phrases: ["Was gibt's Neues bei \(.applicationName)", "Neuigkeiten von \(.applicationName)"],
                    shortTitle: "Was gibt's Neues", systemImageName: "newspaper")
        AppShortcut(intent: ProfileStatusIntent(), phrases: ["Profil-Status in \(.applicationName)", "Wie lange gilt das Profil in \(.applicationName)"],
                    shortTitle: "Profil-Status", systemImageName: "checkmark.seal")
        AppShortcut(intent: AddSourceIntent(), phrases: ["Quelle hinzufügen in \(.applicationName)"],
                    shortTitle: "Quelle hinzufügen", systemImageName: "plus.magnifyingglass")
        AppShortcut(intent: ShowAppIntent(), phrases: ["Öffne \(\.$app) in \(.applicationName)"],
                    shortTitle: "App öffnen", systemImageName: "square.grid.2x2")
    }
}

/// Native push (category UPDATE, payload key "install") and home screen quick actions.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Crumb.captureLaunch()
        Background.register()
        let install = UNNotificationAction(identifier: "INSTALL", title: "Installieren", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: "UPDATE", actions: [install], intentIdentifiers: []),
                                          UNNotificationCategory(identifier: "OFFLINE_UPDATE", actions: [install], intentIdentifiers: [])])
        Task {
            if (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true {
                await MainActor.run { application.registerForRemoteNotifications() }
            }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { try? await Server.post("/api/apns", ["token": deviceToken.hex]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let id = response.notification.request.content.userInfo["offlineUpdate"] as? String {  // offline update: sign on the device
            await MainActor.run {
                Offline.pendingUpdate = id
                NotificationCenter.default.post(name: Offline.updateNotification, object: nil)
            }
            return
        }
        // default tap and the "Installieren" action both open the install link
        if let s = response.notification.request.content.userInfo["install"] as? String, let u = URL(string: s) {
            await MainActor.run { UIApplication.shared.open(u) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { Self.quickAction(item) }  // cold start
        let c = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    static func quickAction(_ item: UIApplicationShortcutItem) {
        Task { try? await Server.post(item.type == "updates" ? "/api/updates" : "/api/resign-all") }
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        AppDelegate.quickAction(shortcutItem)
        completionHandler(true)
    }
}
