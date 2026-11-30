import Foundation

// Build 199: history is read once and kept for good. Each source remembers how far its last successful read got
// ("sync.*"), and only what came after is read again.

/// Writes files off the screen's thread, one after another.
enum DiskWriter {
    private static let queue = DispatchQueue(label: "teslar.disk", qos: .utility)
    static func write(_ data: Data, to url: URL) {
        queue.async { try? data.write(to: url, options: .atomic) }
    }
    /// Waits for anything still being written (before a backup copies the files).
    static func flush() { queue.sync {} }
}

enum SyncMark {
    static func get(_ key: String) -> Date? { UserDefaults.standard.object(forKey: "sync." + key) as? Date }
    static func set(_ key: String, _ d: Date?) {
        if let d { UserDefaults.standard.set(d, forKey: "sync." + key) } else { UserDefaults.standard.removeObject(forKey: "sync." + key) }
    }
}
