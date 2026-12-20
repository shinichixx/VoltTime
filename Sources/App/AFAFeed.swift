import Foundation

/// Fetches the monthly AFA from Suruhanjaya Tenaga's public page (st.gov.my/AFA) so the month's rate is recorded
/// without typing it. The page has no API; its chart data is a list like `{ month: "DEC", year: "2026", rate: 0.0379 }`
/// (RM/kWh). A rate typed by hand, or a bill rate already saved, is never replaced; only months this feed filled
/// itself (`tariff.afaAuto`) are refreshed. Any failure (offline, page changed) is silent: the latest recorded AFA stays in use.
enum AFAFeed {
    static let autoKey = "tariff.afaAuto"        // ["yyyy-MM": true] months filled by this feed
    private static let checkedKey = "share.afaChecked"
    private static let url = URL(string: "https://www.st.gov.my/AFA")!
    private static let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    static func isAuto(_ day: Date) -> Bool {
        (UserDefaults.standard.dictionary(forKey: autoKey) as? [String: Bool])?[Tariff.month(day)] == true
    }

    /// "yyyy-MM" → sen/kWh from the page text. Rates outside ±20 sen are ignored as a misread.
    static func parse(_ html: String) -> [String: Double] {
        let pattern = #"month:\s*"([A-Za-z]{3})"\s*,\s*year:\s*"(\d{4})"\s*,\s*rate:\s*(-?\d+(?:\.\d+)?)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var out: [String: Double] = [:]
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            guard let mi = months.firstIndex(of: ns.substring(with: m.range(at: 1)).uppercased()),
                  let rate = Double(ns.substring(with: m.range(at: 3))), abs(rate) <= 0.2 else { continue }
            out[String(format: "%@-%02d", ns.substring(with: m.range(at: 2)), mi + 1)] = (rate * 10000).rounded() / 100
        }
        return out
    }

    /// At app open / return to front; at most once every 6 hours.
    static func refresh(force: Bool = false) async {
        let d = UserDefaults.standard
        if !force, Date().timeIntervalSince1970 - d.double(forKey: checkedKey) < 6 * 3600 { return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return }
        let found = parse(html)
        guard !found.isEmpty else { return }
        d.set(Date().timeIntervalSince1970, forKey: checkedKey)
        var afa = d.dictionary(forKey: Tariff.afaKey) as? [String: Double] ?? [:]
        var auto = d.dictionary(forKey: autoKey) as? [String: Bool] ?? [:]
        var changed = false
        for (month, sen) in found where afa[month] == nil || (auto[month] == true && afa[month] != sen) {
            afa[month] = sen
            auto[month] = true
            changed = true
        }
        guard changed else { return }
        d.set(afa, forKey: Tariff.afaKey)
        d.set(auto, forKey: autoKey)
        await MainActor.run { Tariff.reload() }
    }
}
