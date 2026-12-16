import Foundation

/// Teams link validation and chat-message rules shared with the Windows app.
public enum TeamsLink {
    public static let hosts: Set<String> = [
        "teams.microsoft.com",
        "teams.cloud.microsoft",
        "teams.live.com"
    ]

    public static func valid(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(),
              hosts.contains(host) else {
            return false
        }
        let path = components.path
        return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
    }

    /// The `msteams://` URL that asks the desktop app to handle the meeting.
    public static func desktopLink(_ raw: String) -> String? {
        guard valid(raw) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count > "https://".count else { return nil }
        return "msteams://" + String(value.dropFirst("https://".count))
    }

    /// Enough of a saved link to recognise it, without showing the whole meeting id.
    public static func hint(_ raw: String) -> String? {
        guard let parts = URLComponents(string: raw), let host = parts.host else { return nil }
        return host + "/…" + String(parts.path.filter { $0.isLetter || $0.isNumber }.suffix(6))
    }

    public static func validChatMessage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text.utf16.count <= 160 else { return false }
        for scalar in text.unicodeScalars {
            if scalar.value == 0x2028 || scalar.value == 0x2029 ||
                CharacterSet.controlCharacters.contains(scalar) {
                return false
            }
        }
        return true
    }
}
