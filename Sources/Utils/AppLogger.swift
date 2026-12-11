import Foundation
#if os(iOS)
import os
#endif

enum AppLogger {
    private static let queue = DispatchQueue(label: "com.lidarforge.applogger", qos: .utility)
    private static let maxLogBytes: UInt64 = 1_500_000

    static var logFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let logsDir = docs.appendingPathComponent("Logs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: logsDir.path) {
            try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        }
        return logsDir.appendingPathComponent("lidarforge.log")
    }

    static func log(_ category: String, _ message: String) {
        let timestamp = formattedTimestamp()
        let line = "[\(timestamp)] [\(category)] \(message)\n"
        queue.async {
            writeLine(line)
        }
    }

    static func readLog() -> String {
        queue.sync {
            let url = logFileURL
            guard FileManager.default.fileExists(atPath: url.path),
                  let text = try? String(contentsOf: url, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return "Sin logs todavía."
            }
            return text
        }
    }

    static func clear() {
        queue.sync {
            let url = logFileURL
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func freeMemoryMB() -> Int? {
        #if os(iOS)
        return Int(os_proc_available_memory() / (1024 * 1024))
        #else
        return nil
        #endif
    }

    private static func writeLine(_ line: String) {
        let fm = FileManager.default
        let url = logFileURL
        guard let data = line.data(using: .utf8) else { return }

        if fm.fileExists(atPath: url.path),
           let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? UInt64,
           size > maxLogBytes {
            let backupURL = url.deletingLastPathComponent().appendingPathComponent("lidarforge.log.bak")
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: url, to: backupURL)
        }

        if fm.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                handle.write(data)
            }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func formattedTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }
}
