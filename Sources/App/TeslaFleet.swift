import SwiftUI
import WebKit

// Build 256: Tesla's own Fleet API, used only for Supercharger charging history (the Supercharger meter's
// "Energy Delivered" and the amount billed, as the Tesla app shows them). Teslar signs in with the owner's own
// developer app (Client ID / Secret typed on the phone, kept in the Keychain). Tesla's refresh tokens work once
// each, so Teslar keeps its own sign-in, separate from Home Assistant's Tesla Fleet integration.

enum TeslaFleet {
    static let clientIDKey = "teslaFleetClientID"   // Keychain
    static let secretKey = "teslaFleetSecret"
    static let refreshKey = "teslaFleetRefresh"
    static let accessKey = "teslaFleetAccess"
    static let expiryKey = "teslaFleet.expiry"      // UserDefaults
    static let baseKey = "teslaFleet.base"
    static let redirectKey = "teslaFleet.redirect"
    /// Already allowed on most owners' apps (Home Assistant's): Teslar catches it before it loads.
    static let defaultRedirect = "https://my.home-assistant.io/redirect/oauth"
    static let naBase = "https://fleet-api.prd.na.vn.cloud.tesla.com"
    static let tokenURL = URL(string: "https://fleet-auth.prd.vn.cloud.tesla.com/oauth2/v3/token")!
    static let scope = "openid offline_access vehicle_charging_cmds"

    static var clientID: String? { Keychain.get(clientIDKey).flatMap { $0.isEmpty ? nil : $0 } }
    static var signedIn: Bool { Keychain.get(refreshKey).map { !$0.isEmpty } ?? false }
    static var redirect: String {
        let r = UserDefaults.standard.string(forKey: redirectKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return r.isEmpty ? defaultRedirect : r
    }
    static var base: String { UserDefaults.standard.string(forKey: baseKey) ?? naBase }

    static func authorizeURL(state: String) -> URL? {
        guard let id = clientID else { return nil }
        var c = URLComponents(string: "https://auth.tesla.com/oauth2/v3/authorize")!
        c.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: id),
            .init(name: "redirect_uri", value: redirect), .init(name: "scope", value: scope),
            .init(name: "state", value: state), .init(name: "locale", value: "en-US"),
        ]
        return c.url
    }

    static func signOut() {
        for k in [refreshKey, accessKey] { Keychain.set("", for: k) }
        UserDefaults.standard.removeObject(forKey: expiryKey)
        SyncMark.set("fleet", nil)
    }
}

/// One Supercharger session as Tesla billed it.
struct FleetCharge {
    let start: Date
    let kWh: Double?
    let cost: Double
    let currency: String?
    let minutes: Int?
}

/// Token handling in one place, so a refresh token is never used twice at once.
actor TeslaFleetAuth {
    static let shared = TeslaFleetAuth()

    /// Code from the sign-in page -> tokens, then the account's region.
    func exchange(code: String) async throws {
        guard let id = TeslaFleet.clientID else { throw APIError(message: "Add the Client ID first") }
        try await token([
            "grant_type": "authorization_code", "client_id": id,
            "client_secret": Keychain.get(TeslaFleet.secretKey) ?? "", "code": code,
            "audience": TeslaFleet.naBase, "redirect_uri": TeslaFleet.redirect, "scope": TeslaFleet.scope,
        ])
        // Malaysia is served from the North America / Asia-Pacific region; Tesla says which one to use.
        if let r = try? await get("/api/1/users/region"),
           let url = ((r["response"] as? [String: Any])?["fleet_api_base_url"] as? String), !url.isEmpty {
            UserDefaults.standard.set(url, forKey: TeslaFleet.baseKey)
        }
    }

    private func access() async throws -> String {
        let exp = UserDefaults.standard.double(forKey: TeslaFleet.expiryKey)
        if let a = Keychain.get(TeslaFleet.accessKey), !a.isEmpty, Date().timeIntervalSince1970 < exp - 300 { return a }
        guard let id = TeslaFleet.clientID, let r = Keychain.get(TeslaFleet.refreshKey), !r.isEmpty else {
            throw APIError(message: "Not signed in to Tesla")
        }
        try await token(["grant_type": "refresh_token", "client_id": id, "refresh_token": r])
        return Keychain.get(TeslaFleet.accessKey) ?? ""
    }

    private func token(_ form: [String: String]) async throws {
        var req = URLRequest(url: TeslaFleet.tokenURL, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-._~")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let a = obj["access_token"] as? String else {
            if form["grant_type"] == "refresh_token" { TeslaFleet.signOut() }   // used or revoked: sign in again
            throw APIError(message: "Tesla sign-in failed: " + ((obj["error_description"] ?? obj["error"]) as? String ?? "no answer"))
        }
        Keychain.set(a, for: TeslaFleet.accessKey)
        if let r = obj["refresh_token"] as? String { Keychain.set(r, for: TeslaFleet.refreshKey) }
        let life = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 28_800
        UserDefaults.standard.set(Date().timeIntervalSince1970 + life, forKey: TeslaFleet.expiryKey)
    }

    func get(_ path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        var c = URLComponents(string: TeslaFleet.base + path)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: c.url!, timeoutInterval: 20)
        let token = try await access()
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw APIError(message: "Tesla error \(code) " + (String(data: data, encoding: .utf8)?.prefix(120) ?? ""))
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Supercharger sessions since `from` (50 a page, at most 10 pages).
    func history(vin: String, from: Date, to: Date) async throws -> [FleetCharge] {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        var out: [FleetCharge] = []
        for page in 1...10 {
            let obj = try await get("/api/1/dx/charging/history", query: [
                "vin": vin, "startTime": f.string(from: from), "endTime": f.string(from: to),
                "pageNo": "\(page)", "pageSize": "50",
            ])
            let root = obj["response"] as? [String: Any] ?? obj
            let list = root["data"] as? [[String: Any]] ?? []
            out += list.compactMap(Self.parse)
            if list.count < 50 { break }
        }
        return out
    }

    private static func parse(_ r: [String: Any]) -> FleetCharge? {
        guard let s = (r["chargeStartDateTime"] as? String).flatMap(HAClient.parseISO) else { return nil }
        func num(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue ?? (any as? String).flatMap(Double.init) }
        var kWh = 0.0, kwhSeen = false, cost = 0.0, currency: String?
        for fee in r["fees"] as? [[String: Any]] ?? [] {
            cost += num(fee["totalDue"]) ?? 0
            currency = currency ?? fee["currencyCode"] as? String
            let uom = (fee["uom"] as? String ?? "").lowercased()
            if (fee["feeType"] as? String ?? "").uppercased() == "CHARGING", uom == "kwh" {
                kWh += ["usageBase", "usageTier1", "usageTier2", "usageTier3", "usageTier4"].compactMap { num(fee[$0]) }.reduce(0, +)
                kwhSeen = true
            }
        }
        let end = ((r["unlatchDateTime"] ?? r["chargeStopDateTime"]) as? String).flatMap(HAClient.parseISO)
        return FleetCharge(start: s, kWh: kwhSeen && kWh > 0 ? kWh : nil, cost: cost, currency: currency,
                           minutes: end.map { max(Int(($0.timeIntervalSince(s) / 60).rounded()), 0) })
    }
}

// MARK: - Connection › Tesla

struct TeslaFleetPage: View {
    @State private var clientID = ""
    @State private var secret = ""
    @State private var redirect = ""
    @State private var signingIn = false
    @State private var note: String?
    @State private var signedIn = TeslaFleet.signedIn
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                TCaption(text: "Developer app")
                field("Client ID", text: $clientID, secure: false, tag: 0)
                field("Client Secret", text: $secret, secure: true, tag: 1)
                field("Redirect URL", text: $redirect, secure: false, tag: 2, last: true)
                Button { save(); signingIn = true } label: {
                    Text(signedIn ? "Sign in again" : "Save & sign in to Tesla").font(.app(size: 15, weight: .medium))
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(RoundedRectangle(cornerRadius: 12).fill(TSurface.selected))
                }
                .buttonStyle(.plain)
                .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.horizontal, 20).padding(.top, 16)
                if signedIn {
                    Button { TeslaFleet.signOut(); signedIn = false; note = "Signed out." } label: {
                        Text("Sign out").font(.app(size: 14, weight: .medium)).foregroundStyle(CarColors.amber)
                    }
                    .buttonStyle(.plain).padding(.top, 14)
                }
                if let note { TFootnote(text: note, color: TeslaDark.rowLabel) }
                Text("Used only for Supercharger history: the Supercharger meter's Energy Delivered and the amount Tesla billed, read once per session. Until you sign in, public sessions use Tessie's figures. Copy the Client ID and Secret from developer.tesla.com › your app › Credentials. The Redirect URL must be one of your app's Allowed Redirect URIs; Home Assistant's (the default) is caught by Teslar before it opens. Everything is kept in the iPhone Keychain and never goes into backups.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .teslaPage("Tesla", black: true)
        .onAppear {
            clientID = TeslaFleet.clientID ?? ""
            secret = Keychain.get(TeslaFleet.secretKey) ?? ""
            redirect = TeslaFleet.redirect
        }
        .sheet(isPresented: $signingIn) {
            TeslaSignInSheet { code in
                signingIn = false
                guard let code else { note = "Sign-in cancelled."; return }
                Task {
                    do {
                        try await TeslaFleetAuth.shared.exchange(code: code)
                        signedIn = true
                        note = "Signed in. Supercharger history is read next time Charge History opens."
                    } catch { note = error.localizedDescription }
                }
            }
        }
    }

    private func save() {
        focus = nil
        Keychain.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), for: TeslaFleet.clientIDKey)
        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: TeslaFleet.secretKey)
        UserDefaults.standard.set(redirect.trimmingCharacters(in: .whitespacesAndNewlines), forKey: TeslaFleet.redirectKey)
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool, tag: Int, last: Bool = false) -> some View {
        TRow(title, last: last) {
            Group {
                if secure { SecureField(title, text: text) } else { TextField(title, text: text) }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .multilineTextAlignment(.trailing).focused($focus, equals: tag)
            .font(.app(size: 14)).frame(width: 190, alignment: .trailing)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(TSurface.field))
        }
    }
}

/// Tesla's sign-in page; the redirect back is caught here and never loaded.
private struct TeslaSignInSheet: View {
    let done: (String?) -> Void
    @State private var state = UUID().uuidString

    var body: some View {
        NavigationStack {
            Group {
                if let url = TeslaFleet.authorizeURL(state: state) {
                    TeslaWeb(url: url, redirect: TeslaFleet.redirect, state: state, done: done)
                } else {
                    Text("Add the Client ID first.").font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                }
            }
            .navigationTitle("Tesla")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } } }
        }
    }
}

private struct TeslaWeb: UIViewRepresentable {
    let url: URL
    let redirect: String
    let state: String
    let done: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()   // nothing of the sign-in is kept on the phone
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = context.coordinator
        w.load(URLRequest(url: url))
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: TeslaWeb
        init(_ p: TeslaWeb) { parent = p }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let u = action.request.url, u.absoluteString.hasPrefix(parent.redirect) else {
                decisionHandler(.allow); return
            }
            decisionHandler(.cancel)
            let items = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let code = items.first { $0.name == "code" }?.value
            let state = items.first { $0.name == "state" }?.value
            parent.done(state == parent.state ? code : nil)
        }
    }
}
