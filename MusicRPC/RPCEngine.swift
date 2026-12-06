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
    @Published var coverURL: URL?
    @Published var spotifyStatus = ""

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
    private let motion = MotionArtworkService()
    private let coverHost = CoverHostService()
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
        coverURL = nil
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
        if found == nil, c.showSpotify { found = await pollSpotify(c) }
        if found != nil, found?.source != .spotify { spotifyStatus = "" }

        currentTrack = found
        if found == nil { coverURL = nil }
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

        // Discord promotes the small image to the big slot when there is no large image, so the Apple Music
        // icon would replace a missing album cover. Only send the badge when the cover itself is present.
        var smallKey: String?
        if c.showSmallBadge, large.key != nil {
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

    /// Picks the large image. Animated candidates, in order: the auto-generated GIF for this album
    /// (Apple Music only), then the manual URL template. If none works, the static album art is used
    /// (unless the user turned the fallback off). Nothing is carried over from the previous song.
    private func resolveLargeImage(_ track: Track, _ c: RPCConfig) async -> (key: String?, retry: Bool) {
        guard c.showArtwork, !c.applicationID.isEmpty else {
            artworkStatus = c.showArtwork ? "Artwork needs a Discord Application ID" : ""
            return (nil, false)
        }

        var candidates: [(url: URL, auto: Bool, key: String?)] = []
        var notes: [String] = []
        var retry = false

        if c.animatedArtworkEnabled {
            if c.motionAutoEnabled, track.source == .appleMusic {
                let albumArtist = track.albumArtist ?? ""
                let artist = albumArtist.isEmpty ? track.artist : albumArtist
                if isReal(artist), isReal(track.album) {
                    let key = MotionNaming.key(artist: artist, album: track.album)
                    switch await motion.lookup(key) {
                    case .ready(let u):
                        candidates.append((u, true, key))
                    case .working:
                        notes.append("Creating animated artwork for this album")
                    case .unavailable(let why):
                        notes.append(why)
                    case .startNeeded:
                        if githubToken.isEmpty || c.githubRepo.trimmingCharacters(in: .whitespaces).isEmpty {
                            notes.append("Automatic animated artwork needs a GitHub repo and token")
                        } else if await motion.enqueue(key) {
                            launchMotionJob(key: key, artist: artist, album: track.album, c: c)
                            notes.append("Creating animated artwork for this album")
                        } else {
                            notes.append("Animated artwork queue is full, will retry")
                            retry = true
                        }
                    }
                }
            }
            if let url = AnimatedArtworkURL.build(template: c.animatedArtworkURL,
                                                  title: track.title, artist: track.artist, album: track.album) {
                candidates.append((url, false, nil))
            } else if !c.motionAutoEnabled || track.source != .appleMusic {
                if c.animatedArtworkURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    notes.append("Animated artwork: no URL set")
                } else {
                    notes.append("Animated artwork: URL is invalid (HTTPS required) or song info is missing")
                }
            }
        }

        for cand in candidates {
            let verdict = await animatedValidator.verdict(for: cand.url)
            if let format = verdict.format {
                if let key = await externalAsset(cand.url, appID: c.applicationID) {
                    artworkStatus = "Animated \(format.rawValue) artwork sent to Discord" + (cand.auto ? " (auto-created)" : "")
                    coverURL = track.artworkURL
                    return (key, false)
                }
                notes.append("Discord did not accept the animated URL")
            } else {
                notes.append("Animated artwork unavailable: \(verdict.reason)")
                // The hosted file disappeared: let the pipeline rebuild it next time.
                if cand.auto, verdict.reason == "HTTP 404", let k = cand.key {
                    await motion.forget(k)
                    retry = true
                }
            }
        }

        let note = notes.joined(separator: ". ")
        let animatedAttempted = !candidates.isEmpty
        if animatedAttempted && !c.animatedArtworkFallbackToStatic {
            artworkStatus = note + ". Static fallback is off, so no artwork is shown."
            return (nil, retry)
        }

        var prefix = note.isEmpty ? "" : note + ". "

        // Static cover: Apple's catalog first. For songs it doesn't know (local files, uploads, obscure
        // releases), the cover stored in the phone's own library is hosted on GitHub instead.
        var chosenCover = track.artworkURL
        if chosenCover == nil, track.source == .appleMusic, c.hostLocalCovers {
            let albumArtist = track.albumArtist ?? ""
            let artist = albumArtist.isEmpty ? track.artist : albumArtist
            let key = CoverHostService.key(artist: artist, album: track.album, title: track.title)
            switch await coverHost.lookup(key) {
            case .ready(let u):
                chosenCover = u
            case .working:
                prefix += "Uploading this album's cover. "
            case .unavailable(let why):
                prefix += why + ". "
            case .startNeeded:
                if githubToken.isEmpty || c.githubRepo.trimmingCharacters(in: .whitespaces).isEmpty {
                    prefix += "Add a GitHub repo and token (Style tab) to show covers Apple's catalog doesn't have. "
                } else if let jpeg = AppleMusicSource.localArtworkJPEG() {
                    if await coverHost.enqueue(key) {
                        launchCoverJob(key: key, jpeg: jpeg, c: c)
                        prefix += "Uploading this album's cover. "
                    } else {
                        prefix += "Cover upload queue is full, will retry. "
                        retry = true
                    }
                } else {
                    prefix += "This song has no artwork in your library. "
                }
            }
        }

        coverURL = chosenCover
        guard let cover = chosenCover else {
            artworkStatus = prefix + "No cover found"
            return (nil, retry)
        }
        if let key = await externalAsset(cover, appID: c.applicationID) {
            artworkStatus = prefix + "Using static artwork"
            return (key, retry)
        }
        artworkStatus = prefix + "Could not upload artwork to Discord, will retry"
        return (nil, true)
    }

    private func launchCoverJob(key: String, jpeg: Data, c: RPCConfig) {
        let cfg = CoverHostConfig(repo: c.githubRepo, branch: c.githubBranch, folder: c.githubFolder, token: githubToken)
        Task { [weak self] in
            guard let self else { return }
            await self.coverHost.process(key: key, jpeg: jpeg, cfg: cfg)
            self.motionFinished()   // resend presence so the hosted cover (or the failure note) shows up
        }
    }

    private func isReal(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !t.hasPrefix("Unknown")
    }

    private var githubToken: String {
        (Keychain.get("github.token") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func launchMotionJob(key: String, artist: String, album: String, c: RPCConfig) {
        let cfg = MotionConfig(apiBase: c.motionAPIBase, repo: c.githubRepo,
                               branch: c.githubBranch, folder: c.githubFolder, token: githubToken)
        Task { [weak self] in
            guard let self else { return }
            await self.motion.process(key: key, artist: artist, album: album, cfg: cfg) { message in
                await self.setArtworkStatus(message)
            }
            self.motionFinished()
        }
    }

    func setArtworkStatus(_ message: String) { artworkStatus = message }

    /// A conversion finished (or failed): resend presence so the new GIF, or the fallback, appears.
    private func motionFinished() {
        if running { lastSignature = nil }
    }

    func clearMotionCache() {
        Task {
            await motion.clearAll()
            await coverHost.clearAll()
        }
    }

    /// Polls Spotify and records, in plain words, why nothing came back (shown in Connections and Live).
    private func pollSpotify(_ c: RPCConfig) async -> Track? {
        guard !c.spotifyClientID.isEmpty else {
            spotifyStatus = "Add your Spotify Client ID in Connections"
            return nil
        }
        guard spotify.loggedIn else {
            spotifyStatus = "Log in to Spotify in Connections"
            return nil
        }
        guard let token = await spotify.accessToken(clientID: c.spotifyClientID) else {
            spotifyStatus = "Your Spotify login expired. Log in again"
            return nil
        }
        switch await SpotifySource.poll(token: token) {
        case .playing(let t):
            spotifyStatus = "Spotify is connected and playing"
            return t
        case .paused:
            spotifyStatus = "Spotify is paused"
            return nil
        case .idle(let why):
            spotifyStatus = why
            return nil
        }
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
