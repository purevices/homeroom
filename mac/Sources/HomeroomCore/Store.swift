import Foundation

/// Atomic-ish preferences storage with a last-good backup and corrupt-file
/// quarantine. Behaviour matches `Store` in `src/Schedule.cs`.
public final class Store {
    public let url: URL
    private let fallbackCalendarURL: URL?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public var backupURL: URL {
        URL(fileURLWithPath: url.path + ".bak")
    }

    public init(url: URL, includeExecutableCalendar: Bool = true, fallbackCalendarURL: URL? = nil) {
        self.url = url
        if includeExecutableCalendar, let fallbackCalendarURL {
            self.fallbackCalendarURL = fallbackCalendarURL
        } else {
            self.fallbackCalendarURL = nil
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    public func load(seedURL: URL?) -> Preferences {
        if let saved = tryRead(url) {
            saved.normalize()
            mergeCalendar(saved)
            return saved
        }

        let mainExists = FileManager.default.fileExists(atPath: url.path)
        if mainExists {
            Log.warn("Preferences could not be read: \(url.path)")
        }

        if let backup = tryRead(backupURL) {
            backup.normalize()
            let cleared = !mainExists || quarantine(url)
            if cleared {
                do {
                    try save(backup)
                } catch {
                    Log.error("Restore preferences backup", error)
                }
            }
            mergeCalendar(backup)
            Log.info("Recovered preferences from \(backupURL.path)")
            return backup
        }

        if mainExists {
            _ = quarantine(url)
            Log.warn("Preferences were corrupt; starting from the seed.")
        }

        let preferences = Preferences()
        if let seedURL,
           let data = try? Data(contentsOf: seedURL),
           let links = try? JSONDecoder().decode([String: String].self, from: data) {
            preferences.Links = links
        }
        mergeCalendar(preferences)
        return preferences
    }

    public func save(_ preferences: Preferences) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try encoder.encode(preferences)

        if FileManager.default.fileExists(atPath: url.path) {
            let backup = backupURL
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: url, to: backup)
        }
        try data.write(to: url, options: .atomic)
    }

    public func record(_ preferences: Preferences, _ period: Period?) throws {
        guard let period else { return }
        if preferences.Opened.contains(period.key) { return }
        let previous = preferences.Opened
        var opened = previous
        opened.append(period.key)
        if opened.count > 64 { opened = Array(opened.suffix(64)) }
        preferences.Opened = opened
        do {
            try save(preferences)
        } catch {
            preferences.Opened = previous
            throw error
        }
    }

    public func reserveChatAttempt(_ preferences: Preferences, _ period: Period?) throws -> Bool {
        guard let period else { return false }
        if preferences.ChatAttempts.contains(period.key) { return false }
        let previous = preferences.ChatAttempts
        var attempts = previous
        attempts.append(period.key)
        if attempts.count > 64 { attempts = Array(attempts.suffix(64)) }
        preferences.ChatAttempts = attempts
        do {
            try save(preferences)
        } catch {
            preferences.ChatAttempts = previous
            throw error
        }
        return true
    }

    private func tryRead(_ file: URL) -> Preferences? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do {
            let data = try Data(contentsOf: file)
            return try decoder.decode(Preferences.self, from: data)
        } catch {
            Log.error("Read preferences \(file.path)", error)
            return nil
        }
    }

    private func quarantine(_ file: URL) -> Bool {
        do {
            guard FileManager.default.fileExists(atPath: file.path) else { return true }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let name = file.lastPathComponent + ".corrupt-" + formatter.string(from: Date()) + ".json"
            let target = file.deletingLastPathComponent().appendingPathComponent(name)
            try FileManager.default.moveItem(at: file, to: target)
            Log.warn("Quarantined unreadable preferences as \(target.path)")
            return true
        } catch {
            Log.error("Quarantine preferences", error)
            return false
        }
    }

    private func mergeCalendar(_ preferences: Preferences) {
        let local = url.deletingLastPathComponent().appendingPathComponent("calendar.local.json")
        var calendarURL: URL?
        if FileManager.default.fileExists(atPath: local.path) {
            calendarURL = local
        } else if let fallback = fallbackCalendarURL,
                  FileManager.default.fileExists(atPath: fallback.path) {
            calendarURL = fallback
        }
        guard let calendarURL else { return }

        do {
            let data = try Data(contentsOf: calendarURL)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let dates = Preferences.normalizeDates(object["NoClassDates"] as? [String])
            let times = Preferences.normalizeTimes(object["EarlyDismissal"] as? [String: String])
            preferences.NoClassDates = Preferences.normalizeDates(preferences.NoClassDates + dates)
            for (key, value) in times {
                preferences.EarlyDismissal[key] = value
            }
            Log.info("Loaded calendar overrides from \(calendarURL.path)")
        } catch {
            Log.error("Read calendar.local.json", error)
        }
    }
}
