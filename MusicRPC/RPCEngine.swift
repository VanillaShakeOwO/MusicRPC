import Foundation
import AVFoundation
import Network
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class RPCEngine: ObservableObject {
    let settings: SettingsStore
    let gateway = DiscordGateway()
    let spotify = SpotifyAuth()
    @Published var track: Track?
    @Published var running = false

    private var loop: Task<Void, Never>?
    private var lastSent: String?
    private var assetCache: [URL: String] = [:]
    private let keepAlive = SilentAudio()
    private let networkMonitor = NetworkMonitor()

    init(settings: SettingsStore) {
        self.settings = settings
        setupNetworkMonitor()
    }

    var token: String { Keychain.get("discord.token") ?? "" }

    func start() {
        guard !token.isEmpty else { return }
        running = true
        keepAlive.start()
        gateway.connect(token: token)
        networkMonitor.start()
        
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() {
        running = false
        loop?.cancel()
        keepAlive.stop()
        networkMonitor.stop()
        gateway.setPresence(activities: [], status: settings.config.status)
        gateway.disconnect()
        lastSent = nil
        track = nil
        updateLiveActivity(for: nil)
    }

    private func setupNetworkMonitor() {
        networkMonitor.onNetworkRestored = { [weak self] in
            guard let self = self, self.running else { return }
            self.gateway.connect(token: self.token)
        }
    }

    private func tick() async {
        let c = settings.config
        var found: Track?
        if c.enabled {
            if c.showAppleMusic { found = await AppleMusicSource.current() }
            if found == nil, c.showSpotify, !c.spotifyClientID.isEmpty,
               let t = await spotify.accessToken(clientID: c.spotifyClientID) { found = await SpotifySource.current(token: t) }
        }
        track = found
        updateLiveActivity(for: found)
        
        guard let t = found else {
            if lastSent != "none" {
                let idleAct: [String: Any] = ["name": c.idleText, "type": 0]
                gateway.setPresence(activities: c.idleText.isEmpty ? [] : [idleAct], status: c.status)
                lastSent = "none"
            }
            return
        }
        let hasCachedArt = t.artworkURL == nil || assetCache[t.artworkURL!] != nil
        let sig = "\(t.source)|\(t.title)|\(t.artist)|\(t.isPlaying)|\(Int(Date().timeIntervalSince1970 - Double(t.positionMs) / 1000) / 3)|\(hasCachedArt)|\(c)"
        guard sig != lastSent else { return }
        lastSent = sig
        let activity = await buildActivity(t, c)
        gateway.setPresence(activities: [activity], status: c.status)
    }

    private func fill(_ template: String, _ t: Track) -> String {
        template.replacingOccurrences(of: "{title}", with: t.title)
            .replacingOccurrences(of: "{artist}", with: t.artist)
            .replacingOccurrences(of: "{album}", with: t.album)
            .replacingOccurrences(of: "{app}", with: t.source.rawValue)
    }

    private func buildActivity(_ t: Track, _ c: RPCConfig) async -> [String: Any] {
        var a: [String: Any] = ["name": fill(c.activityName, t), "type": 2]
        let d = fill(c.details, t), s = fill(c.state, t)
        if !d.isEmpty { a["details"] = d }
        if !s.isEmpty { a["state"] = s }
        if !c.applicationID.isEmpty { a["application_id"] = c.applicationID }
        
        if c.showTimestamps, t.durationMs > 0, t.isPlaying {
            let start = Int(Date().timeIntervalSince1970 * 1000) - t.positionMs
            a["timestamps"] = ["start": start, "end": start + t.durationMs]
        }
        
        if c.showArtwork, let url = t.artworkURL, !c.applicationID.isEmpty,
           let key = await externalAsset(url, appID: c.applicationID) {
            var assets: [String: Any] = ["large_image": key]
            let lt = fill(c.largeText, t); if !lt.isEmpty { assets["large_text"] = lt }
            
            if c.showSmallBadge {
                let baseKey = (t.source == .appleMusic) ? c.appleMusicAssetKey : c.spotifyAssetKey
                assets["small_image"] = t.isPlaying ? baseKey : "paused"
                let st = fill(c.smallBadgeText, t)
                assets["small_text"] = st.isEmpty ? t.title : st
            }
            a["assets"] = assets
        }
        return a
    }

    private func externalAsset(_ url: URL, appID: String) async -> String? {
    if let k = assetCache[url] { return k }
    
    // Ensure the URL is valid for upload (must be http/https or a reachable endpoint)
    // Local file paths need to be properly handled or uploaded via a web proxy if Discord rejects file:// URLs.
    guard url.scheme == "http" || url.scheme == "https" else {
        // If it's a local file path (like Apple Music temp files), you may need a hosting bridge 
        // or to pass direct web-hosted CDNs if available.
        return nil
    }

    var req = URLRequest(url: URL(string: "https://discord.com/api/v9/applications/\(appID)/external-assets")!)
    req.httpMethod = "POST"
    req.setValue(token, forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [url.absoluteString]])
    
    guard let (d, resp) = try? await URLSession.shared.data(for: req),
          let httpResponse = resp as? HTTPURLResponse,
          httpResponse.statusCode == 200,
          let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]],
          let path = arr.first?["external_asset_path"] as? String else {
        return nil
    }
    
    let key = "mp:" + path
    assetCache[url] = key
    return key
}

    private func updateLiveActivity(for track: Track?) {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let state = MusicRPCAttributes.ContentState(
                trackTitle: track?.title ?? "Idle",
                artistName: track?.artist ?? "Waiting for music",
                isRunning: running
            )
            Task {
                for activity in Activity<MusicRPCAttributes>.activities {
                    await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(60)))
                }
            }
        }
        #endif
    }
}

final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "NetworkMonitorQueue")
    var onNetworkRestored: (() -> Void)?
    var isConnected = true

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            let connected = path.status == .satisfied
            if !self.isConnected && connected {
                DispatchQueue.main.async { self.onNetworkRestored?() }
            }
            self.isConnected = connected
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }
}

final class SilentAudio {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!
        buf.frameLength = 44100   
        engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: fmt)
        try? engine.start()
        node.scheduleBuffer(buf, at: nil, options: .loops)
        node.play()
    }
    func stop() { node.stop(); engine.stop() }
}
