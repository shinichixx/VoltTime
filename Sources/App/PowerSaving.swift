import SwiftUI

/// Power saving (build 253).

/// False while a picture is in the app but can't be seen (the house behind My Car, the car behind My Home,
/// either one behind a sub-page): its animations rest.
private struct SceneLiveKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var sceneLive: Bool {
        get { self[SceneLiveKey.self] }
        set { self[SceneLiveKey.self] = newValue }
    }
}

/// Frame rate for drawn animations: 60 fps is smooth to the eye and half the work of ProMotion's 120.
enum AnimationRate {
    static let normal: Double = 1.0 / 60
}

/// Waits longer between tries while a server can't be reached: 5, 15, 30, then 60 s.
struct RetryBackoff {
    private(set) var failures = 0
    mutating func succeeded() { failures = 0 }
    mutating func failed() { failures += 1 }
    func seconds(normal: Double) -> Double {
        switch failures {
        case 0: return normal
        case 1: return max(normal, 15)
        case 2: return max(normal, 30)
        default: return max(normal, 60)
        }
    }
}

/// Date formatters made once and reused (making one is slow).
enum SharedFormat {
    private static var cache: [String: DateFormatter] = [:]
    private static let lock = NSLock()

    /// A formatter for `pattern` in the phone's time zone (`locale`: an identifier such as "en_GB").
    static func date(_ pattern: String, locale: String? = nil) -> DateFormatter {
        let key = pattern + "|" + (locale ?? "")
        lock.lock(); defer { lock.unlock() }
        if let f = cache[key] { return f }
        let f = DateFormatter()
        if let locale { f.locale = Locale(identifier: locale) }
        f.dateFormat = pattern
        cache[key] = f
        return f
    }
}
