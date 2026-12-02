import Foundation

/// Rolling diagnostic log. Paths and format intentionally match the Windows
/// edition's `classbell.log` so support instructions stay familiar.
public enum Log {
    public static var silent = false
    public static var folder: URL = FileManager.default
        .urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Classbell", isDirectory: true)

    private static let lock = NSLock()
    private static let limit: UInt64 = 1024 * 1024
    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        return formatter
    }()

    public static func info(_ message: String) {
        write("INFO", message, nil)
    }

    public static func warn(_ message: String) {
        write("WARN", message, nil)
    }

    public static func error(_ context: String, _ error: Error) {
        write("ERROR", context, error)
    }

    public static func redact(_ url: String?) -> String? {
        guard let url, let query = url.firstIndex(of: "?") else { return url }
        return String(url[..<query]) + "?..."
    }

    private static func write(_ level: String, _ message: String, _ error: Error?) {
        if silent { return }
        lock.lock()
        defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("classbell.log")
            rotateIfNeeded(file)

            var line = "\(timestamp.string(from: Date())) \(level) \(message)"
            if let error {
                line += " | \(String(reflecting: type(of: error))): \(error.localizedDescription)"
            }
            line += "\n"

            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            // Logging must never take the app down.
        }
    }

    private static func rotateIfNeeded(_ file: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attributes[.size] as? NSNumber,
              size.uint64Value >= limit else {
            return
        }
        let previous = folder.appendingPathComponent("classbell.previous.log")
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: file, to: previous)
    }
}
