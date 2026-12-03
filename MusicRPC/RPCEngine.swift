import Foundation
import Combine

@MainActor
final class RPCEngine: ObservableObject {
    @Published var running = false
    @Published var currentTrack: Track?
    @Published var statusMessage = "Stopped"

    private let settings: SettingsStore
    private let gateway = DiscordGateway()
    private let spotify = SpotifyAuth()
    private var loopTask: Task<Void, Never>?
    private var assetCache: [URL: String] = [:]

    private var token: String {
        Keychain.get("discord.token") ?? ""
    }

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func start() {
        guard !running else { return }
        guard !token.isEmpty else {
            statusMessage = "Missing Discord token"
            return
        }

        running = true
        statusMessage = "Connecting..."
        gateway.connect(token: token)

        loopTask = Task {
            while running && !Task.isCancelled {
                await tick()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() {
        running = false
        loopTask?.cancel()
        loopTask = nil
        gateway.disconnect()
        currentTrack = nil
        statusMessage = "Stopped"
    }

    private func tick() async {
        let c = settings.config
        guard c.enabled else {
            statusMessage = "Paused"
            return
        }

        var found: Track?

        if c.showAppleMusic {
            found = await AppleMusicSource.current()
        }

        if found == nil && c.showSpotify, !c.spotifyClientID.isEmpty {
            if let t = await spotify.accessToken(clientID: c.spotifyClientID) {
                found = await SpotifySource.current(token: t)
            }
        }

        currentTrack = found

        guard let track = found, track.isPlaying else {
            statusMessage = c.idleText.isEmpty ? "Idle" : c.idleText
            gateway.clearPresence(status: c.status)
            return
        }

        statusMessage = "\(track.title) - \(track.artist)"

        var largeImageKey: String?
        if c.showArtwork, let artURL = track.artworkURL, !c.applicationID.isEmpty {
            largeImageKey = await externalAsset(artURL, appID: c.applicationID)
        }

        let details = formatTemplate(c.details, track: track)
        let state = formatTemplate(c.state, track: track)
        let largeText = formatTemplate(c.largeText, track: track)

        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let startTimestamp = c.showTimestamps ? (nowMs - track.positionMs) : nil
        let endTimestamp = c.showTimestamps ? (nowMs - track.positionMs + track.durationMs) : nil

        let payload = PresencePayload(
            applicationID: c.applicationID,
            name: c.activityName.isEmpty ? "Music" : c.activityName,
            details: details,
            state: state,
            largeImage: largeImageKey,
            largeText: largeText,
            smallImage: c.showSmallBadge ? (track.source == .appleMusic ? "applemusic" : "spotify") : nil,
            smallText: c.showSmallBadge ? c.smallBadgeText : nil,
            startTimestamp: startTimestamp,
            endTimestamp: endTimestamp,
            status: c.status
        )

        gateway.updatePresence(payload)
    }

    private func formatTemplate(_ template: String, track: Track) -> String {
        template
            .replacingOccurrences(of: "{title}", with: track.title)
            .replacingOccurrences(of: "{artist}", with: track.artist)
            .replacingOccurrences(of: "{album}", with: track.album)
    }

    private func requestTypeFix(_ request: URLRequest) -> URLRequest {
        var mutableRequest = request
        return mutableRequest
    }

    private func externalAsset(_ url: URL, appID: String) async -> String? {
        if let k = assetCache[url] { return k }
        guard url.scheme == "https" || url.scheme == "http" else { return nil }

        guard let endpoint = URL(string: "https://discord.com/api/v9/applications/\(appID)/external-assets") else {
            return nil
        }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [url.absoluteString]])

        let finalRequest = requestTypeFix(req)

        guard let (d, resp) = try? await URLSession.shared.data(for: finalRequest),
              let httpResponse = resp as? HTTPURLResponse else {
            return nil
        }

        if httpResponse.statusCode == 200,
           let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]],
           let path = arr.first?["external_asset_path"] as? String {
            let key = "mp:" + path
            assetCache[url] = key
            return key
        } else {
            if let responseString = String(data: d, encoding: .utf8) {
                print("Discord external asset error response (\(httpResponse.statusCode)): \(responseString)")
            }
            return nil
        }
    }
}
