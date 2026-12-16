import Foundation
import ServiceManagement

/// Start at login: SMAppService on macOS 13 and later, a per-user LaunchAgent on macOS 12.
enum LoginItem {
    /// Only works for a packaged `.app`.
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    private static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(AppIdentity.bundleIdentifier).plist")
    }

    static var isEnabled: Bool {
        guard available else { return false }
        if #available(macOS 13, *) { return SMAppService.mainApp.status == .enabled }
        return FileManager.default.fileExists(atPath: agentURL.path)
    }

    static var requiresApproval: Bool {
        guard available else { return false }
        if #available(macOS 13, *) { return SMAppService.mainApp.status == .requiresApproval }
        return false
    }

    static func set(_ enabled: Bool) throws {
        guard available else {
            throw NSError(
                domain: "Homeroom.LoginItem",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Start at login needs the packaged Homeroom app."]
            )
        }
        if #available(macOS 13, *) {
            let status = SMAppService.mainApp.status
            if enabled {
                if status == .notRegistered || status == .notFound { try SMAppService.mainApp.register() }
            } else if status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        } else if enabled {
            let agent: [String: Any] = [
                "Label": AppIdentity.bundleIdentifier,
                "ProgramArguments": [Bundle.main.executablePath ?? "", "--tray"],
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua"
            ]
            try FileManager.default.createDirectory(
                at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
                .write(to: agentURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: agentURL.path) {
            try FileManager.default.removeItem(at: agentURL)
        }
    }

    static func openSystemSettings() {
        if #available(macOS 13, *) { SMAppService.openSystemSettingsLoginItems() }
    }
}
