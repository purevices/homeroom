import Foundation
import ServiceManagement

enum LoginItem {
    /// `SMAppService.mainApp` only works for a packaged `.app`.
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static var isEnabled: Bool {
        guard available else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        guard available else { return false }
        return SMAppService.mainApp.status == .requiresApproval
    }

    static func set(_ enabled: Bool) throws {
        guard available else {
            throw NSError(
                domain: "Homeroom.LoginItem",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Start at login needs the packaged Homeroom app."]
            )
        }
        if enabled {
            let status = SMAppService.mainApp.status
            if status == .notRegistered || status == .notFound {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status != .notRegistered {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
