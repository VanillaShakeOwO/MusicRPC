import Foundation
import Combine
import AVFoundation

@MainActor
final class RPCEngine: ObservableObject {
    @Published var running = false
    @Published var currentTrack: Track?
    @Published var statusMessage = "Stopped"
    @Published var discordStatus = "Disconnected"
    @Published var artworkStatus = ""

    let spotify = SpotifyAuth()
    private let settings: SettingsStore
    private let gateway = DiscordGateway()
    private var loopTask: Task<Void, Never>?
    private var assetCache: [URL: String] = [:]
    private let keepAlive = SilentAudio()
    private var lastSignature: String?
    private var lastStartMs = 0
    private var artworkRetryAt: Date?
    private let animatedValidator = AnimatedArtworkValidator()
    private var cancellables = Set<AnyCancellable>()

    private var token: String {
        (Keychain.get("discord.token") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\"", with: "")
    }

    init(settings: SettingsStore) {
        self.settings = settings
        gateway.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.discordStatus = $0 }
            .store(in: &cancellables)
    }

    func start() {
        guard !running else { return }
        let t = token
        guard !t.isEmpty else {
            statusMessage = "Missing Discord token"
            return
        }
        running = true
        statusMessage = "Starting…"
        lastSignature = nil
        keepAlive.start()                                   // keeps the app alive in the background
        Task { _ = await AppleMusicSource.requestAccess() } // asks for Apple Music permission
        gateway.connect(token: t)

        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func stop() {
        running = false
        loopTask?.cancel()
        loopTask = nil
        keepAlive.stop()
        gateway.disconnect()
        currentTrack = nil
        lastSignature = nil
        artworkRetryAt = nil
        artworkStatus = ""
        statusMessage = "Stopped"
    }

    private func tick() async {
        let c = settings.config
        guard c.enabled else {
            statusMessage = "Paused"
            sendClear(c)
            return
        }

        var found: Track?
        if c.showAppleMusic, let t = await AppleMusicSource.current(), t.isPlaying { found = t }
        if found == nil, c.showSpotify, !c.spotifyClientID.isEmpty,
           let tok = await spotify.accessToken(clientID: c.spotifyClientID),
           let t = await SpotifySource.current(token: tok), t.isPlaying { found = t }

        currentTrack = found
        guard let track = found else {
            if c.showAppleMusic && AppleMusicSource.isDenied {
                statusMessage = "Apple Music access denied: enable it in iOS Settings"
            } else {
                statusMessage = c.idleText.isEmpty ? "Nothing playing" : c.idleText
            }
            sendClear(c)
            return
        }
        statusMessage = "\(track.source.rawValue): \(track.title) - \(track.artist)"

        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let startMs = nowMs - track.positionMs

        // Only talk to Discord when the song, the settings, or the playback position (a seek) changed.
        // The static artwork URL is part of the signature so presence is refreshed as soon as a
        // lookup that failed earlier succeeds. A failed Discord asset upload is retried after 30 s.
        let sig = "\(track.source.rawValue)|\(track.title)|\(track.artist)|\(track.album)|\(track.artworkURL?.absoluteString ?? "-")|\(c)"
        let retryDue = artworkRetryAt.map { Date() >= $0 } ?? false
        if sig == lastSignature, abs(startMs - lastStartMs) < 4000, !retryDue { return }
        lastSignature = sig
        lastStartMs = startMs

        let large = await resolveLargeImage(track, c)

        var smallKey: String?
        if c.showSmallBadge {
            if track.source == .appleMusic {
                // Fetch Apple's official Music app icon and register it as an
                // external Discord asset so it can be used as the small RPC image.
                if !c.applicationID.isEmpty, let appIconURL = await AppleMusicSource.appIconURL() {
                    smallKey = await externalAsset(appIconURL, appID: c.applicationID)
                }
                // Keep the user's configured asset key as a fallback if Apple's
                // lookup service is temporarily unavailable.
                if smallKey == nil, !c.appleMusicAssetKey.isEmpty {
                    smallKey = c.appleMusicAssetKey
                }
            } else {
                smallKey = c.spotifyAssetKey
            }
        }

        let payload = PresencePayload(
            applicationID: c.applicationID,
            name: c.activityName.isEmpty ? "Music" : format(c.activityName, track),
            details: format(c.details, track),
            state: format(c.state, track),
            largeImage: large.key,
            largeText: format(c.largeText, track),
            smallImage: smallKey,
            smallText: c.showSmallBadge ? format(c.smallBadgeText, track) : nil,
            startTimestamp: c.showTimestamps ? startMs : nil,
            endTimestamp: c.showTimestamps && track.durationMs > 0 ? startMs + track.durationMs : nil,
            status: c.status
        )

        // The song may have changed, or the user may have pressed Stop, while we were awaiting the network.
        guard running, !Task.isCancelled else { return }
        artworkRetryAt = large.retry ? Date().addingTimeInterval(30) : nil
        gateway.updatePresence(payload)
    }

    /// Picks the large image: animated artwork if enabled and usable, otherwise the static album art.
    /// Nothing is carried over from the previous song; this runs from scratch for every new payload.
    private func resolveLargeImage(_ track: Track, _ c: RPCConfig) async -> (key: String?, retry: Bool) {
        guard c.showArtwork, !c.applicationID.isEmpty else {
            artworkStatus = c.showArtwork ? "Artwork needs a Discord Application ID" : ""
            return (nil, false)
        }

        var animatedAttempted = false
        var animatedNote = ""
        if c.animatedArtworkEnabled {
            if let url = AnimatedArtworkURL.build(template: c.animatedArtworkURL,
                                                  title: track.title, artist: track.artist, album: track.album) {
                animatedAttempted = true
                let verdict = await animatedValidator.verdict(for: url)
                if let format = verdict.format {
                    if let key = await externalAsset(url, appID: c.applicationID) {
                        artworkStatus = "Animated \(format.rawValue) artwork sent to Discord"
                        return (key, false)
                    }
                    animatedNote = "Discord did not accept the animated URL"
                } else {
                    animatedNote = "Animated artwork unavailable: \(verdict.reason)"
                }
            } else if c.animatedArtworkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                animatedNote = "Animated artwork: no URL set"
            } else {
                animatedNote = "Animated artwork: URL is invalid (HTTPS required) or song info is missing"
            }
        }

        // Fall back to the static album artwork unless the user turned the fallback off
        // for an animated URL that was configured but failed.
        if animatedAttempted && !c.animatedArtworkFallbackToStatic {
            artworkStatus = animatedNote + ". Static fallback is off, so no artwork is shown."
            return (nil, false)
        }

        let suffix = animatedNote.isEmpty ? "" : animatedNote + ". "
        guard let staticURL = track.artworkURL else {
            artworkStatus = suffix + "No matching static artwork found"
            return (nil, false)
        }
        if let key = await externalAsset(staticURL, appID: c.applicationID) {
            artworkStatus = suffix + "Using static artwork"
            return (key, false)
        }
        artworkStatus = suffix + "Could not upload artwork to Discord, will retry"
        return (nil, true)
    }

    private func sendClear(_ c: RPCConfig) {
        let sig = "clear|\(c.status)"
        guard sig != lastSignature else { return }
        lastSignature = sig
        gateway.clearPresence(status: c.status)
    }

    private func format(_ template: String, _ t: Track) -> String {
        template
            .replacingOccurrences(of: "{title}", with: t.title)
            .replacingOccurrences(of: "{artist}", with: t.artist)
            .replacingOccurrences(of: "{album}", with: t.album)
            .replacingOccurrences(of: "{app}", with: t.source.rawValue)
    }

    /// Converts an image URL into a Discord "mp:external/..." asset key.
    private func externalAsset(_ url: URL, appID: String) async -> String? {
        if let k = assetCache[url] { return k }
        guard let endpoint = URL(string: "https://discord.com/api/v9/applications/\(appID)/external-assets") else { return nil }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["urls": [url.absoluteString]])
        guard let (d, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]],
              let path = arr.first?["external_asset_path"] as? String else { return nil }
        let key = "mp:" + path
        if assetCache.count > 500 { assetCache.removeAll() }
        assetCache[url] = key
        return key
    }
}

/// Plays inaudible audio (mixing with other apps) so iOS keeps the app alive in the background.
final class SilentAudio {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var attached = false

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100)!
        buf.frameLength = 44100   // zero-filled = silence
        if !attached {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: fmt)
            attached = true
        }
        try? engine.start()
        node.scheduleBuffer(buf, at: nil, options: .loops)
        node.play()
    }

    func stop() { node.stop(); engine.stop() }
}
