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

/// Siri / Shortcuts / Spotlight entries without any setup.
struct SignierenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckUpdatesIntent(), phrases: ["Suche Updates mit \(.applicationName)", "Updates suchen mit \(.applicationName)"],
                    shortTitle: "Updates suchen", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: ResignAllIntent(), phrases: ["Signiere alles neu mit \(.applicationName)", "Alles neu signieren mit \(.applicationName)"],
                    shortTitle: "Alles neu signieren", systemImageName: "signature")
        AppShortcut(intent: InstallAppIntent(), phrases: ["Installiere \(\.$app) mit \(.applicationName)"],
                    shortTitle: "App installieren", systemImageName: "arrow.down.app")
    }
}

/// Native push (category UPDATE, payload key "install") and home screen quick actions.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let install = UNNotificationAction(identifier: "INSTALL", title: "Installieren", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: "UPDATE", actions: [install], intentIdentifiers: [])])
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
