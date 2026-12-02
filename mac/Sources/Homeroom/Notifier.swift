import Foundation
import HomeroomCore
import UserNotifications

/// Thin wrapper around UserNotifications. If the app runs without a bundle
/// identifier (for example `swift run`), notifications quietly turn into logs.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private lazy var center = UNUserNotificationCenter.current()
    private var available: Bool { Bundle.main.bundleIdentifier != nil }
    private var authorized = false

    private override init() {
        super.init()
        if available { center.delegate = self }
    }

    func requestAuthorization() {
        guard available else { return }
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, error in
            if let error {
                Log.error("Request notification permission", error)
            }
            DispatchQueue.main.async {
                self?.authorized = granted
            }
        }
    }

    func notify(title: String, body: String) {
        guard available, authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { Log.error("Show notification", error) }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
