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
    @Published var soundCloudImportStatus = ""
    @Published var youtubeMusicImportStatus = ""
    @Published private(set) var youtubeMusicDetectionStatus = "Waiting for RPC to start"
    @Published private(set) var importedYouTubeMusicTrack: Track?
    @Published private(set) var soundCloudDetectionStatus = "Waiting for RPC to start"
    @Published private(set) var importedSoundCloudTrack: Track?

    let spotify = SpotifyAuth()
    private let settings: SettingsStore
    private let gateway = DiscordGateway()
    private var loopTask: Task<Void, Never>?
    private var assetCache: [URL: String] = [:]
    private let keepAlive = SilentAudio()
    private var lastSignature: String?
    private var lastStartMs = 0
    private var artworkRetryAt: Date?
    private var lastPlayingAt = Date()
    private var lastPlayingSource: MusicSource = .appleMusic
    private var lastSpotify: Track?
    /// After this long without anything playing, a paused song is dropped from Discord.
    private static let pauseWindow: TimeInterval = 30 * 60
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
        lastPlayingAt = Date()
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

    /// Imports a public SoundCloud track link. This is an explicit fallback because iOS does not
    /// provide third-party apps with unrestricted access to SoundCloud's live player metadata.
    func importSoundCloudLink(_ value: String) async {
        soundCloudImportStatus = "Resolving SoundCloud link…"
        do {
            let track = try await SoundCloudSource.resolve(sharedURL: value)
            importedSoundCloudTrack = track
            currentTrack = track
            coverURL = track.artworkURL
            soundCloudImportStatus = "Imported: \(track.title). Clear this import when you stop listening."
            lastSignature = nil
        } catch {
            soundCloudImportStatus = error.localizedDescription
        }
    }

    func importYouTubeMusicLink(_ value: String) async {
        youtubeMusicImportStatus = "Resolving Laya track link…"
        do {
            let track = try await YouTubeMusicSource.resolve(sharedURL: value)
            importedYouTubeMusicTrack = track
            currentTrack = track
            coverURL = track.artworkURL
            youtubeMusicImportStatus = "Imported: \(track.title). Clear this import when you stop listening."
            lastSignature = nil
        } catch {
            youtubeMusicImportStatus = error.localizedDescription
        }
    }

    func clearYouTubeMusicImport() {
        importedYouTubeMusicTrack = nil
        youtubeMusicImportStatus = "Laya import cleared."
        lastSignature = nil
    }

    func clearSoundCloudImport() {
        importedSoundCloudTrack = nil
        soundCloudImportStatus = "SoundCloud link cleared."
        lastSignature = nil
    }

    func stop() {
        running = false
        loopTask?.cancel()
        loopTask = nil
        keepAlive.stop()
        gateway.disconnect()
        currentTrack = nil
        lastSpotify = nil
        lastSignature = nil
        artworkRetryAt = nil
        artworkStatus = ""
        coverURL = nil
        statusMessage = "Stopped"
    }

    private func tick() async {
        var c = settings.config
        guard c.enabled else {
            statusMessage = "Paused"
            sendClear(c)
            return
        }

        var apple: Track?
        var spotifyTrack: Track?
        // Best-effort private MediaRemote probe. It is isolated and time-bounded; failure
        // simply falls back to the existing sources and never blocks the RPC loop.
        let soundCloudLive = await SoundCloudMetadataProbe.current()
        soundCloudDetectionStatus = SoundCloudMetadataProbe.status
        let youtubeMusicLive: Track?
        if c.showYouTubeMusic {
            // Preferred path: LayaRPC exports Laya's own Now Playing data through the shared App Group.
            // MediaRemote remains a best-effort fallback for builds where the bridge is not injected.
            if let sharedLaya = await LayaAppGroupSource.current() {
                youtubeMusicLive = sharedLaya
                youtubeMusicDetectionStatus = "Connected to Laya via App Group"
            } else {
                youtubeMusicLive = await SoundCloudMetadataProbe.current(
                    for: .youtubeMusic, bundleID: YouTubeMusicSource.bundleIdentifier, displayName: "Laya"
                )
                youtubeMusicDetectionStatus = SoundCloudMetadataProbe.status
            }
        } else { youtubeMusicLive = nil }
        if c.showAppleMusic { apple = await AppleMusicSource.current() }
        if apple?.isPlaying != true, soundCloudLive?.isPlaying != true, youtubeMusicLive?.isPlaying != true, c.showSpotify { spotifyTrack = await pollSpotify(c) }

        var found: Track?
        if let sharedSoundCloud = importedSoundCloudTrack {
            found = sharedSoundCloud
        } else if c.showYouTubeMusic, let importedYouTube = importedYouTubeMusicTrack {
            found = importedYouTube
        } else if let liveYouTube = youtubeMusicLive {
            found = liveYouTube
        } else if let liveSoundCloud = soundCloudLive {
            found = liveSoundCloud
        } else if let a = apple, a.isPlaying {
            found = a
        } else if let s = spotifyTrack, s.isPlaying {
            found = s
        } else {
            // Nothing is playing: keep the last song up as "paused", preferring the player that played last.
            let candidates = lastPlayingSource == .spotify ? [spotifyTrack, apple] : [apple, spotifyTrack]
            found = candidates.compactMap { $0 }.first
        }
        if let f = found {
            if f.isPlaying {
                lastPlayingAt = Date()
                lastPlayingSource = f.source
            } else if Date().timeIntervalSince(lastPlayingAt) > Self.pauseWindow {
                found = nil          // quiet for a long time: stop showing it
            }
        }
        if found != nil, found?.source != .spotify { spotifyStatus = "" }

        currentTrack = found
        if let track = found, track.isPlaying {
            MusicRPCFeatureStore.shared.record(track)
        }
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
        statusMessage = "\(track.source.rawValue): \(track.title) - \(track.artist)" + (track.isPlaying ? "" : " (paused)")

        // Album-specific overrides are layered over the global profile without mutating saved settings.
        if let rule = MusicRPCFeatureStore.shared.matchingRule(artist: track.albumArtist ?? track.artist, album: track.album) {
            if !rule.activityName.isEmpty { c.activityName = rule.activityName }
            if !rule.details.isEmpty { c.details = rule.details }
            if !rule.state.isEmpty { c.state = rule.state }
            if !rule.largeText.isEmpty { c.largeText = rule.largeText }
            if !rule.smallBadgeURL.isEmpty { c.customBadgeEnabled = true; c.customBadgeURL = rule.smallBadgeURL }
            if !rule.smallBadgeText.isEmpty { c.customBadgeText = rule.smallBadgeText }
            if !rule.animatedArtworkURL.isEmpty { c.animatedArtworkEnabled = true; c.animatedArtworkURL = rule.animatedArtworkURL }
        }

        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let startMs = nowMs - track.positionMs

        // Only talk to Discord when the song, the settings, or the playback position (a seek) changed.
        // The static artwork URL is part of the signature so presence is refreshed as soon as a
        // lookup that failed earlier succeeds. A failed Discord asset upload is retried after 30 s.
        let albumArtistForMatch = track.albumArtist ?? track.artist
        let manualArtwork = MusicRPCFeatureStore.shared.manualMatch(artist: albumArtistForMatch, album: track.album)
        let manualSignature = manualArtwork.map { "\($0.artworkArtist ?? "")|\($0.artworkAlbum)|\($0.artworkURL)" } ?? "-"
        let sig = "\(track.source.rawValue)|\(track.title)|\(track.artist)|\(track.album)|\(track.artworkURL?.absoluteString ?? "-")|\(manualSignature)|\(track.isPlaying)|\(c)"
        let retryDue = artworkRetryAt.map { Date() >= $0 } ?? false
        // A paused song has no moving position, so only a playing one can have been "seeked".
        let moved = track.isPlaying && abs(startMs - lastStartMs) >= 4000
        if sig == lastSignature, !moved, !retryDue { return }
        lastSignature = sig
        lastStartMs = startMs

        let large = await resolveLargeImage(track, c)

        // Discord promotes the small image to the big slot when there is no large image, so the Apple Music
        // icon would replace a missing album cover. Only send the badge when the cover itself is present.
        var smallKey: String?
        var resolvedSmallText = c.showSmallBadge ? format(c.smallBadgeText, track) : nil
        var badgeRetry = false
        if large.key != nil, track.source != .soundcloud && track.source != .youtubeMusic, c.customBadgeEnabled,
           let badgeURL = URL(string: c.customBadgeURL), AnimatedArtworkURL.isAllowedPublicHTTPS(badgeURL),
           !c.applicationID.isEmpty {
            smallKey = await externalAsset(badgeURL, appID: c.applicationID)
            resolvedSmallText = format(c.customBadgeText, track)
        }
        if (c.showSmallBadge || track.source == .soundcloud || track.source == .youtubeMusic), large.key != nil, smallKey == nil {
            switch track.source {
            case .appleMusic:
                if !c.applicationID.isEmpty, let appIconURL = await AppleMusicSource.appIconURL() {
                    smallKey = await externalAsset(appIconURL, appID: c.applicationID)
                }
                if smallKey == nil, !c.appleMusicAssetKey.isEmpty { smallKey = c.appleMusicAssetKey }
            case .spotify:
                if !c.applicationID.isEmpty, let iconURL = await SpotifySource.appIconURL() {
                    smallKey = await externalAsset(iconURL, appID: c.applicationID)
                }
                if smallKey == nil, !c.spotifyAssetKey.isEmpty { smallKey = c.spotifyAssetKey }
            case .youtubeMusic:
                if !c.applicationID.isEmpty, let iconURL = await YouTubeMusicSource.appIconURL() {
                    smallKey = await externalAsset(iconURL, appID: c.applicationID)
                }
                badgeRetry = smallKey == nil
                resolvedSmallText = "Laya"
            case .soundcloud:
                if !c.applicationID.isEmpty {
                    if let iconURL = await SoundCloudSource.appIconURL() {
                        smallKey = await externalAsset(iconURL, appID: c.applicationID)
                    }
                    badgeRetry = smallKey == nil
                }
                resolvedSmallText = "SoundCloud"
            }
        }

        // Paused songs show a label on line 2 and no moving progress bar.
        let paused = !track.isPlaying
        var stateText = format(c.state, track)
        let pausedLabel = c.pausedLabel.trimmingCharacters(in: .whitespaces)
        if paused, !pausedLabel.isEmpty { stateText += stateText.isEmpty ? pausedLabel : " · " + pausedLabel }

        let payload = PresencePayload(
            applicationID: c.applicationID,
            name: c.activityName.isEmpty ? "Music" : format(c.activityName, track),
            details: format(c.details, track),
            state: stateText,
            largeImage: large.key,
            largeText: format(c.largeText, track),
            smallImage: smallKey,
            smallText: resolvedSmallText,
            startTimestamp: c.showTimestamps && !paused ? startMs : nil,
            endTimestamp: c.showTimestamps && !paused && track.durationMs > 0 ? startMs + track.durationMs : nil,
            status: c.status,
            activityType: [0, 2, 3, 5].contains(c.activityType) ? c.activityType : 2
        )

        // The song may have changed, or the user may have pressed Stop, while we were awaiting the network.
        guard running, !Task.isCancelled else { return }
        artworkRetryAt = (large.retry || badgeRetry) ? Date().addingTimeInterval(30) : nil
        if c.transitionStyle == "Gentle" {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard running, currentTrack?.title == track.title,
                  currentTrack?.artist == track.artist, currentTrack?.album == track.album else { return }
        }
        gateway.updatePresence(payload)
    }

    /// Picks the large image. Animated candidates, in order: the auto-generated Apple Music motion-artwork
    /// GIF for this album (works with either Apple Music or Spotify playback), then the manual URL template. If none works, the static album art is used
    /// (unless the user turned the fallback off). Nothing is carried over from the previous song.
    private func resolveLargeImage(_ track: Track, _ c: RPCConfig) async -> (key: String?, retry: Bool) {
        let albumArtistForMatch = track.albumArtist ?? track.artist
        let manualArtwork = MusicRPCFeatureStore.shared.manualMatch(artist: albumArtistForMatch, album: track.album)
        let matchedAlbum = manualArtwork?.artworkAlbum ?? track.album
        let matchedArtist = manualArtwork?.artworkArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferredStaticCover = MusicRPCFeatureStore.shared.savedArtwork(
            artist: (matchedArtist?.isEmpty == false ? matchedArtist! : albumArtistForMatch), album: matchedAlbum
        ) ?? track.artworkURL
        guard c.showArtwork, !c.applicationID.isEmpty else {
            artworkStatus = c.showArtwork ? "Artwork needs a Discord Application ID" : ""
            return (nil, false)
        }

        var candidates: [(url: URL, auto: Bool, key: String?)] = []
        var notes: [String] = []
        var retry = false

        if c.animatedArtworkEnabled {
            let albumArtist = track.albumArtist ?? track.artist
            let manual = MusicRPCFeatureStore.shared.manualMatch(artist: albumArtist, album: track.album)
            let manualArtist = manual?.artworkArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
            let lookupArtist = manualArtist?.isEmpty == false ? manualArtist! : albumArtist
            if let rawManualURL = manual?.artworkURL.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawManualURL.isEmpty, let manualURL = URL(string: rawManualURL),
               AnimatedArtworkURL.isAllowedPublicHTTPS(manualURL) {
                // A user-specified animated URL is always tested before automatic sources.
                candidates.append((manualURL, false, nil))
            }
            if c.motionAutoEnabled {
                let artist = lookupArtist
                let lookupAlbum = manual?.artworkAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? manual!.artworkAlbum : track.album
                if isReal(artist), isReal(lookupAlbum) {
                    let key = MotionNaming.key(artist: artist, album: lookupAlbum)
                    switch await motion.lookup(key) {
                    case .ready(let u):
                        candidates.append((u, true, key))
                    case .working:
                        notes.append("Creating animated artwork for this album")
                    case .unavailable(let why):
                        notes.append(why)
                    case .startNeeded:
                        if githubToken.isEmpty {
                            notes.append("Automatic animated artwork needs a GitHub token")
                        } else if await motion.enqueue(key) {
                            launchMotionJob(key: key, artist: artist, album: track.album, lookupAlbum: lookupAlbum, artworkURL: track.artworkURL, c: c)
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
            } else if !c.motionAutoEnabled {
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
                    coverURL = preferredStaticCover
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
        var chosenCover = preferredStaticCover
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
                if githubToken.isEmpty {
                    prefix += "Add a GitHub token (Style tab) to show covers Apple's catalog doesn't have. "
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
        let cfg = CoverHostConfig(repo: AppDefaults.githubRepo, branch: c.githubBranch, folder: c.githubFolder, token: githubToken)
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

    private func launchMotionJob(key: String, artist: String, album: String, lookupAlbum: String, artworkURL: URL?, c: RPCConfig) {
        let cfg = MotionConfig(apiBase: c.motionAPIBase, repo: AppDefaults.githubRepo,
                               branch: c.githubBranch, folder: c.githubFolder, token: githubToken)
        Task { [weak self] in
            guard let self else { return }
            await self.motion.process(key: key, artist: artist, album: album, lookupAlbum: lookupAlbum,
                                      currentArtworkURL: artworkURL, cfg: cfg) { message in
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
        guard spotify.loggedIn else {
            spotifyStatus = "Log in to Spotify in Connections"
            return nil
        }
        guard let token = await spotify.accessToken(clientID: AppDefaults.spotifyClientID) else {
            spotifyStatus = "Your Spotify login expired. Log in again"
            return nil
        }
        switch await SpotifySource.poll(token: token) {
        case .playing(let t):
            lastSpotify = t
            spotifyStatus = "Spotify is connected and playing"
            return t
        case .paused(let t):
            lastSpotify = t
            spotifyStatus = "Spotify is paused"
            return t
        case .idle(let why):
            // Spotify reports no playback: assume the last song is paused.
            spotifyStatus = why + ". Showing the last song as paused"
            return lastSpotify?.pausedCopy()
        case .failed(let why):
            spotifyStatus = why
            return lastSpotify?.pausedCopy()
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
            .replacingOccurrences(of: "{albumArtist}", with: t.albumArtist ?? t.artist)
            .replacingOccurrences(of: "{source}", with: t.source.rawValue)
            .replacingOccurrences(of: "{app}", with: t.source.rawValue)
            .replacingOccurrences(of: "{duration}", with: t.durationMs > 0 ? Self.formatDuration(t.durationMs) : "")
    }

    private static func formatDuration(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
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
