import AppKit
import Foundation

enum AppIdentity {
    static var isManual: Bool {
        if ProcessInfo.processInfo.arguments.contains("--manual") { return true }
        return (Bundle.main.object(forInfoDictionaryKey: "HomeroomEdition") as? String) == "manual"
    }

    static var name: String {
        isManual ? "Homeroom Manual" : "Homeroom"
    }

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? (isManual ? "com.purevices.homeroom.manual" : "com.purevices.homeroom")
    }

    /// Sent by a second launch so the running copy can reveal its dashboard.
    static var showDashboardNotification: Notification.Name {
        Notification.Name("\(bundleIdentifier).showDashboard")
    }

    static var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    static var applicationSupport: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Classbell", isDirectory: true)
    }

    static var preferencesURL: URL {
        applicationSupport.appendingPathComponent("preferences.json")
    }

    static var logsURL: URL {
        FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Classbell", isDirectory: true)
    }

    static var isInApplications: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        return path.hasPrefix("/Applications/") ||
            path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    static var dashboardRoot: URL? {
        var candidates: [URL] = []
        if let environment = ProcessInfo.processInfo.environment["HOMEROOM_DASHBOARD"], !environment.isEmpty {
            candidates.append(URL(fileURLWithPath: environment, isDirectory: true))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("dashboard", isDirectory: true))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("dashboard", isDirectory: true))

        let workingDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        candidates.append(workingDirectory.appendingPathComponent("Homeroom/dist/desktop", isDirectory: true))
        candidates.append(workingDirectory.appendingPathComponent("../Homeroom/dist/desktop", isDirectory: true))

        for candidate in candidates {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("desktop.html").path) {
                return candidate.standardizedFileURL
            }
        }
        return nil
    }

    static var seedURL: URL? {
        let local = applicationSupport.appendingPathComponent("meeting-links.local.json")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        if let bundled = Bundle.main.url(forResource: "meeting-links.local", withExtension: "json") {
            return bundled
        }
        return nil
    }

    static var calendarFallbackURL: URL? {
        Bundle.main.url(forResource: "calendar.local", withExtension: "json")
    }

    static func prepareApplicationSupport() {
        try? FileManager.default.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
    }
}
