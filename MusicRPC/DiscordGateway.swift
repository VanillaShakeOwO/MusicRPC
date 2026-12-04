import Foundation

/// Minimal Discord gateway client: connects with the account token and pushes presence updates (op 3).
final class DiscordGateway: NSObject, ObservableObject {
    @Published var status = "Disconnected"

    private var task: URLSessionWebSocketTask?
    private let session = URLSession(configuration: .default)
    private var token = ""
    private var seq: Int?
    private var heartbeat: Task<Void, Never>?
    private var lastPresence: [String: Any] = DiscordGateway.presence(activities: [], status: "online")
    private var shouldRun = false
    private var ready = false
    private var generation = 0

    static func presence(activities: [[String: Any]], status: String) -> [String: Any] {
        ["since": NSNull(), "activities": activities, "status": status, "afk": false]
    }

    func connect(token: String) {
        self.token = token
        shouldRun = true
        open()
    }

    func disconnect() {
        shouldRun = false
        ready = false
        generation += 1
        heartbeat?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        publish("Disconnected")
    }

    func updatePresence(_ p: PresencePayload) {
        var a: [String: Any] = ["name": p.name, "type": 2]   // 2 = Listening
        if !p.applicationID.isEmpty { a["application_id"] = p.applicationID }
        if !p.details.isEmpty { a["details"] = p.details }
        if !p.state.isEmpty { a["state"] = p.state }

        var ts: [String: Any] = [:]
        if let s = p.startTimestamp { ts["start"] = s }
        if let e = p.endTimestamp { ts["end"] = e }
        if !ts.isEmpty { a["timestamps"] = ts }

        var assets: [String: Any] = [:]
        if let i = p.largeImage {
            assets["large_image"] = i
            if let t = p.largeText, !t.isEmpty { assets["large_text"] = t }
        }
        if let i = p.smallImage {
            assets["small_image"] = i
            if let t = p.smallText, !t.isEmpty { assets["small_text"] = t }
        }
        if !assets.isEmpty { a["assets"] = assets }

        setPresence(activities: [a], status: p.status)
    }

    func clearPresence(status: String) {
        setPresence(activities: [], status: status)
    }

    /// Presence is only sent once Discord has accepted the login (READY).
    /// Sending it earlier makes Discord close the socket (code 4003), which causes the reconnect loop.
    func setPresence(activities: [[String: Any]], status: String) {
        lastPresence = Self.presence(activities: activities, status: status)
        if ready { send(["op": 3, "d": lastPresence]) }
    }

    // MARK: - internals
    private func open() {
        generation += 1
        let gen = generation
        ready = false
        seq = nil
        publish("Connecting…")
        let t = session.webSocketTask(with: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!)
        t.maximumMessageSize = 64 * 1024 * 1024   // user-account READY payloads are huge
        task = t
        t.resume()
        receive(t, gen)
    }

    private func receive(_ t: URLSessionWebSocketTask, _ gen: Int) {
        t.receive { [weak self] result in
            guard let self, gen == self.generation else { return }
            switch result {
            case .success(let msg):
                switch msg {
                case .string(let s): self.handle(s)
                case .data(let d): if let s = String(data: d, encoding: .utf8) { self.handle(s) }
                @unknown default: break
                }
                self.receive(t, gen)
            case .failure:
                self.heartbeat?.cancel()
                self.ready = false
                let code = t.closeCode.rawValue
                if code == 4004 {
                    self.shouldRun = false
                    self.publish("Invalid token (4004)")
                    return
                }
                self.publish("Closed (code \(code)), retrying…")
                guard self.shouldRun else { return }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak self] in
                    guard let self, self.shouldRun, gen == self.generation else { return }
                    self.open()
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let op = obj["op"] as? Int else { return }
        if let s = obj["s"] as? Int { seq = s }
        switch op {
        case 10:
            let interval = ((obj["d"] as? [String: Any])?["heartbeat_interval"] as? Double ?? 41250) / 1000
            startHeartbeat(interval)
            identify()
        case 1:
            sendHeartbeat()
        case 7:
            task?.cancel(with: .goingAway, reason: nil)   // Discord asked us to reconnect
        case 9:
            publish("Session invalid")
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in self?.identify() }
        case 0:
            if obj["t"] as? String == "READY" {
                ready = true
                publish("Connected")
                send(["op": 3, "d": lastPresence])   // deliver anything queued while logging in
            }
        default: break
        }
    }

    private func identify() {
        send(["op": 2, "d": [
            "token": token,
            "properties": ["os": "iOS", "browser": "Discord iOS", "device": "iPhone"],
            "presence": lastPresence,
        ] as [String: Any]])
    }

    private func startHeartbeat(_ interval: Double) {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(interval * Double.random(in: 0...1) * 1e9))
            while !Task.isCancelled {
                self?.sendHeartbeat()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1e9))
            }
        }
    }

    private func sendHeartbeat() { send(["op": 1, "d": seq as Any? ?? NSNull()]) }

    private func send(_ payload: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: payload),
              let s = String(data: d, encoding: .utf8) else { return }
        task?.send(.string(s)) { _ in }
    }

    private func publish(_ s: String) { DispatchQueue.main.async { self.status = s } }
}
