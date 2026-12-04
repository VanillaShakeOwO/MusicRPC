import Foundation

/// Minimal Discord gateway client: connects with the account token and pushes presence updates (op 3).
final class DiscordGateway: NSObject, ObservableObject {
    @Published var status = "Disconnected"

    private var task: URLSessionWebSocketTask?
    private var session: URLSession!
    private var token = ""
    private var seq: Int?
    private var heartbeat: Task<Void, Never>?
    private var lastPresence: [String: Any] = DiscordGateway.presence(activities: [], status: "online")
    private var shouldRun = false

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: nil, delegateQueue: nil)
    }

    static func presence(activities: [[String: Any]], status: String) -> [String: Any] {
        ["since": NSNull(), "activities": activities, "status": status, "afk": false]
    }

    func connect(token: String) {
        self.token = token; shouldRun = true; open()
    }

    func disconnect() {
        shouldRun = false; heartbeat?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        publish("Disconnected")
    }

    func updatePresence(_ payload: PresencePayload) {
        var activity: [String: Any] = [
            "name": payload.name,
            "type": 0
        ]
        if !payload.details.isEmpty { activity["details"] = payload.details }
        if !payload.state.isEmpty { activity["state"] = payload.state }

        var timestamps: [String: Any] = [:]
        if let start = payload.startTimestamp { timestamps["start"] = start }
        if let end = payload.endTimestamp { timestamps["end"] = end }
        if !timestamps.isEmpty { activity["timestamps"] = timestamps }

        var assets: [String: Any] = [:]
        if let largeImage = payload.largeImage { assets["large_image"] = largeImage }
        if let largeText = payload.largeText { assets["large_text"] = largeText }
        if let smallImage = payload.smallImage { assets["small_image"] = smallImage }
        if let smallText = payload.smallText { assets["small_text"] = smallText }
        if !assets.isEmpty { activity["assets"] = assets }

        setPresence(activities: [activity], status: payload.status)
    }

    func clearPresence(status: String) {
        setPresence(activities: [], status: status)
    }

    func setPresence(activities: [[String: Any]], status: String) {
        lastPresence = Self.presence(activities: activities, status: status)
        send(["op": 3, "d": lastPresence])
    }

    // MARK: - internals
    private func open() {
        publish("Connecting…")
        seq = nil
        task = session.webSocketTask(with: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!)
        task?.maximumMessageSize = 64 * 1024 * 1024
        task?.resume()
        receive()
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let msg):
                if case .string(let s) = msg { self.handle(s) }
                self.receive()
            case .failure:
                self.heartbeat?.cancel()
                if let code = self.task?.closeCode.rawValue, code == 4004 { self.publish("Invalid token"); self.shouldRun = false; return }
                self.publish("Reconnecting…")
                if self.shouldRun {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if self.shouldRun { self.open() } }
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
        case 1: sendHeartbeat()
        case 0:
            if obj["t"] as? String == "READY" { publish("Connected") }
        case 9: publish("Session invalid"); DispatchQueue.global().asyncAfter(deadline: .now() + 3) { self.identify() }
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
}[span_1](start_span)[span_1](end_span)
