import Foundation

/// One open link to Home Assistant (build 253). Home Assistant sends each change the moment it happens
/// (subscribe_entities), so pages read their values from here instead of asking for every entity again
/// every few seconds. Closes when no page has asked for a minute, and when Teslar goes to the background.
/// When the link is down, HAClient.states falls back to plain requests.
@MainActor
final class HALive {
    static let shared = HALive()

    private var states: [String: HAState] = [:]
    private var wanted: Set<String> = []        // every entity any page has asked for
    private var subscribed: Set<String> = []    // covered by the current subscription's snapshot
    private var pendingList: [String] = []      // sent with the subscription still waiting for its snapshot
    private var awaitingSnapshot = false
    private var subID: Int?
    private var nextID = 1
    private var socket: URLSessionWebSocketTask?
    private var runner: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var connected = false
    private var unsupported = false             // Home Assistant without subscribe_entities: plain requests only
    private var failures = 0
    private var lastWanted = Date.distantPast
    private var lastMessage = Date()
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var waiterID = 0
    private var generation = 0                  // a newer run replaces an older one that is still winding down

    /// Up and holding a snapshot: reads cost nothing and changes arrive as they happen.
    var isLive: Bool { connected && !subscribed.isEmpty }

    /// Values for `ids` from the live link, or nil when it can't give them yet (the caller asks over HTTP).
    func read(_ ids: [String], ha: HAClient) async -> [String: HAState]? {
        guard !unsupported, !ids.isEmpty else { return nil }
        lastWanted = Date()
        let new = Set(ids).subtracting(wanted)
        if !new.isEmpty {
            wanted.formUnion(new)
            if connected { subscribe() }
        }
        start(ha)
        if !subscribed.isSuperset(of: ids) {
            // Just opening: wait a moment for the snapshot. Already failing: don't hold the page up.
            guard failures == 0 else { return nil }
            for _ in 0..<15 where !subscribed.isSuperset(of: ids) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        guard connected, subscribed.isSuperset(of: ids) else { return nil }
        var out: [String: HAState] = [:]
        for id in ids { if let s = states[id] { out[id] = s } }
        return out
    }

    /// Returns when Home Assistant next reports a change (a burst counts once), or after `seconds`.
    func nextChange(orAfter seconds: Double) async {
        guard isLive else { try? await Task.sleep(for: .seconds(seconds)); return }
        waiterID += 1
        let id = waiterID
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                waiters[id] = c
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(seconds))
                    self?.wake(id)
                }
            }
        } onCancel: {
            Task { @MainActor in HALive.shared.wake(id) }
        }
        try? await Task.sleep(for: .milliseconds(400))   // let the rest of a burst land first
    }

    /// Teslar went to the background.
    func stop() {
        generation += 1
        runner?.cancel(); runner = nil
        close()
    }

    // MARK: Link

    private func start(_ ha: HAClient) {
        guard runner == nil else { return }
        generation += 1
        let gen = generation
        runner = Task { [weak self] in await self?.run(ha, gen) }
    }

    private func run(_ ha: HAClient, _ gen: Int) async {
        while !Task.isCancelled, gen == generation {
            do {
                try await connect(ha)
                failures = 0
                subscribe()
                startWatchdog()
                while !Task.isCancelled, let s = socket {
                    let msg = try await s.receive()
                    lastMessage = Date()
                    handle(msg)
                }
            } catch {
                if !Task.isCancelled { await HARoute.shared.reset() }   // try the other address next time
            }
            guard gen == generation else { return }   // replaced: leave the newer link alone
            close()
            if Task.isCancelled || unsupported { break }
            // Nobody has asked for a minute: stay closed until a page asks again.
            if Date().timeIntervalSince(lastWanted) > 60 { break }
            failures += 1
            var b = RetryBackoff()
            for _ in 0..<failures { b.failed() }
            try? await Task.sleep(for: .seconds(b.seconds(normal: 5)))
        }
        if gen == generation { runner = nil }
    }

    private func connect(_ ha: HAClient) async throws {
        let base = await ha.currentBase()
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw APIError(message: "Bad Home Assistant URL") }
        c.scheme = (c.scheme == "https") ? "wss" : "ws"
        c.path = (c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path) + "/api/websocket"
        guard let url = c.url else { throw APIError(message: "Bad Home Assistant URL") }
        let s = URLSession.shared.webSocketTask(with: url)
        s.maximumMessageSize = 16 * 1024 * 1024
        socket = s
        s.resume()
        // A socket that never answers is cut after 10 s (the receive below then fails).
        let guardTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled, self?.connected == false, self?.socket === s { s.cancel(with: .goingAway, reason: nil) }
        }
        defer { guardTask.cancel() }
        _ = try await s.receive()   // auth_required
        try await send(["type": "auth", "access_token": ha.token])
        let reply = Self.object(try await s.receive())
        guard reply["type"] as? String == "auth_ok" else { throw APIError(message: "Home Assistant rejected the token") }
        connected = true
        lastMessage = Date()
        await HARoute.shared.used(base)   // Menu › Connection shows Home Wi-Fi / Tailscale
    }

    private func close() {
        watchdog?.cancel(); watchdog = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connected = false
        subscribed = []
        subID = nil
        for id in Array(waiters.keys) { wake(id) }
    }

    /// Every 20 s: close when idle; ping when quiet; cut a link that stopped answering.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled, let s = self.socket else { return }
                if Date().timeIntervalSince(self.lastWanted) > 60 {
                    self.stop()
                    return
                }
                let quiet = Date().timeIntervalSince(self.lastMessage)
                if quiet > 150 { s.cancel(with: .goingAway, reason: nil); return }
                if quiet > 60 {
                    s.sendPing { err in
                        guard err == nil else { return }
                        Task { @MainActor in HALive.shared.lastMessage = Date() }
                    }
                }
            }
        }
    }

    private func subscribe() {
        guard connected, !wanted.isEmpty else { return }
        if let old = subID { Task { try? await send(["id": takeID(), "type": "unsubscribe_events", "subscription": old]) } }
        let id = takeID()
        subID = id
        pendingList = wanted.sorted()
        awaitingSnapshot = true
        let list = pendingList
        Task { try? await send(["id": id, "type": "subscribe_entities", "entity_ids": list]) }
    }

    private func takeID() -> Int { defer { nextID += 1 }; return nextID }

    private func send(_ obj: [String: Any]) async throws {
        guard let s = socket else { return }
        let d = try JSONSerialization.data(withJSONObject: obj)
        try await s.send(.string(String(decoding: d, as: UTF8.self)))
    }

    // MARK: Messages

    private func handle(_ msg: URLSessionWebSocketTask.Message) {
        let m = Self.object(msg)
        guard let mid = m["id"] as? Int, mid == subID else { return }
        if m["type"] as? String == "result", m["success"] as? Bool == false {
            unsupported = true   // older Home Assistant: plain requests from now on
            stop()
            return
        }
        guard m["type"] as? String == "event", let e = m["event"] as? [String: Any] else { return }
        var changed = false
        if let all = e["a"] as? [String: [String: Any]] {
            if awaitingSnapshot {
                // The first one is the full snapshot for this subscription (absent = no such entity).
                for id in pendingList where all[id] == nil { states[id] = nil }
                subscribed = Set(pendingList)
                awaitingSnapshot = false
            }
            for (id, v) in all { states[id] = Self.state(v) }   // later ones: an entity that has just appeared
            changed = true
        }
        if let diff = e["c"] as? [String: [String: Any]] {
            for (id, d) in diff {
                guard let old = states[id] else { continue }
                var attrs = old.attributes
                var state = old.state
                var lc = old.lastChanged
                if let plus = d["+"] as? [String: Any] {
                    if let s = plus["s"] as? String { state = s }
                    if let a = plus["a"] as? [String: Any] { for (k, v) in a { attrs[k] = v } }
                    if let t = plus["lc"] as? Double { lc = Date(timeIntervalSince1970: t) }
                }
                if let minus = d["-"] as? [String: Any], let gone = minus["a"] as? [String] {
                    for k in gone { attrs[k] = nil }
                }
                states[id] = HAState(state: state, attributes: attrs, lastChanged: lc)
                changed = true
            }
        }
        if let removed = e["r"] as? [String] {
            for id in removed { states[id] = nil }
            changed = true
        }
        if changed { for id in Array(waiters.keys) { wake(id) } }
    }

    private func wake(_ id: Int) {
        waiters.removeValue(forKey: id)?.resume()
    }

    private static func state(_ v: [String: Any]) -> HAState {
        HAState(state: (v["s"] as? String) ?? "unknown",
                attributes: (v["a"] as? [String: Any]) ?? [:],
                lastChanged: (v["lc"] as? Double).map { Date(timeIntervalSince1970: $0) })
    }

    private static func object(_ msg: URLSessionWebSocketTask.Message) -> [String: Any] {
        let data: Data
        switch msg {
        case .string(let s): data = Data(s.utf8)
        case .data(let d): data = d
        @unknown default: data = Data()
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
