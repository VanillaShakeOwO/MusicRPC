import Foundation
import UIKit
import MediaPlayer
import Combine

/// Where artwork comes from today:
///  * Apple Music: the title/artist/album come from MPMusicPlayerController.systemMusicPlayer. Discord needs a
///    URL, and MPMediaItem.artwork is a local UIImage, so `fetchHostedArtworkURL` finds a hosted cover:
///    first an exact lookup by the catalog ID (`playbackStoreID`), then a song search, then an album search.
///    Songs Apple's catalog doesn't have (local files, uploads) fall back to `localArtworkJPEG()`, which the
///    engine uploads to the user's GitHub repo (see CoverHosting.swift).
///  * Spotify: the static album image URL and album-artist metadata from the Web API.
/// Neither source returns animated artwork directly. The engine separately searches Apple's Motion Artwork
/// catalog by album artist and album for either playback source, then converts and hosts a match.
enum AppleMusicSource {
    private static var urlCache: [String: URL] = [:]
    private static var missCache: [String: Date] = [:]
    private static var cachedAppIconURL: URL?
    private static var didResolveAppIcon = false

    private struct AppStoreLookupResponse: Decodable {
        let results: [AppStoreAppResult]
    }

    private struct AppStoreAppResult: Decodable {
        let artworkUrl512: String?
        let artworkUrl100: String?
    }

    /// Returns the official Apple Music app icon from Apple's App Store lookup API.
    /// The URL is cached for the lifetime of the app to avoid repeated lookups.
    static func appIconURL() async -> URL? {
        if didResolveAppIcon { return cachedAppIconURL }

        // Apple Music's App Store numeric ID.
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: "1108187390"),
            URLQueryItem(name: "entity", value: "software")
        ]

        guard let lookupURL = components.url,
              let (data, response) = try? await URLSession.shared.data(from: lookupURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(AppStoreLookupResponse.self, from: data),
              let result = decoded.results.first,
              let artwork = result.artworkUrl512 ?? result.artworkUrl100,
              let url = URL(string: artwork) else {
            didResolveAppIcon = true
            return nil
        }

        cachedAppIconURL = url
        didResolveAppIcon = true
        return url
    }

    static func requestAccess() async -> Bool {
        await withCheckedContinuation { c in
            MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    static var isDenied: Bool {
        let s = MPMediaLibrary.authorizationStatus()
        return s == .denied || s == .restricted
    }

    static func current() async -> Track? {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem, player.playbackState != .stopped else { return nil }
        
        let title = item.title ?? "Unknown Title"
        let artist = item.artist ?? "Unknown Artist"
        let album = item.albumTitle ?? "Unknown Album"
        let durationMs = Int(item.playbackDuration * 1000)
        let positionMs = Int(player.currentPlaybackTime * 1000)
        let isPlaying = player.playbackState == .playing
        
        let artworkURL = await fetchHostedArtworkURL(title: title, artist: artist, album: album, albumArtist: item.albumArtist, storeID: item.playbackStoreID)
        let animatedArtworkURL: URL? = nil
        
        return Track(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            animatedArtworkURL: animatedArtworkURL,
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            source: .appleMusic,
            albumArtist: item.albumArtist
        )
    }

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrackResult]
    }

    private struct ITunesTrackResult: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || CharacterSet.whitespaces.contains($0) }
            .map(String.init)
            .joined()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Title/album without "(feat. X)", "[Deluxe]" or "- Remastered 2011" style suffixes.
    private static func core(_ value: String) -> String {
        var s = value.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+-\\s+.*$", with: "", options: .regularExpression)
        return normalized(s)
    }

    /// Returns nil when the request itself failed (so the caller can tell "network problem" from "no match").
    private static func search(term: String, entity: String) async -> [ITunesTrackResult]? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "50")
        ]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data) else { return nil }
        return decoded.results
    }

    /// Exact lookup by Apple Music / iTunes catalog ID. Far more reliable than matching names, and it works
    /// for obscure songs as long as they are in Apple's catalog.
    private static func lookup(id: String, country: String?) async -> [ITunesTrackResult]? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        var items = [URLQueryItem(name: "id", value: id)]
        if let country { items.append(URLQueryItem(name: "country", value: country)) }
        components.queryItems = items
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data) else { return nil }
        return decoded.results
    }

    /// The cover stored in the phone's own music library (works for local files, uploads and downloads).
    /// Used when Apple's catalog has no match; the engine hosts it so Discord can fetch it.
    static func localArtworkJPEG(maxSide: CGFloat = 600) -> Data? {
        guard let artwork = MPMusicPlayerController.systemMusicPlayer.nowPlayingItem?.artwork,
              let image = artwork.image(at: CGSize(width: maxSide, height: maxSide)),
              image.size.width > 8, image.size.height > 8 else { return nil }
        return image.jpegData(compressionQuality: 0.85)
    }

    private static func fetchHostedArtworkURL(title: String, artist: String, album: String, albumArtist: String?, storeID: String?) async -> URL? {
        let cacheKey = "\(normalized(artist))|\(normalized(album))|\(normalized(title))"
        if let cached = urlCache[cacheKey] { return cached }
        // A song with no reliable match is not searched again on every 5 s poll.
        if let missed = missCache[cacheKey], Date().timeIntervalSince(missed) < 60 { return nil }

        let wantedArtists = [artist, albumArtist ?? ""].map(normalized).filter { !$0.isEmpty }
        func artistMatches(_ candidate: String?) -> Bool {
            guard let candidate else { return false }
            let c = normalized(candidate)
            guard !c.isEmpty else { return false }
            return wantedArtists.contains { $0 == c || $0.contains(c) || c.contains($0) }
        }

        let wantedTitle = normalized(title)
        let wantedTitleCore = core(title)
        let wantedAlbum = normalized(album)
        let wantedAlbumCore = core(album)
        let albumKnown = !wantedAlbum.isEmpty && wantedAlbum != normalized("Unknown Album")

        func hi(_ s: String?) -> URL? {
            guard let s else { return nil }
            return URL(string: s.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
        }

        // Pass 0: the catalog ID that Apple Music itself gives us. Authoritative, so no name matching needed.
        if let id = storeID, id != "0", !id.isEmpty, id.allSatisfy({ $0.isNumber }) {
            let region = Locale.current.region?.identifier.lowercased()
            for country in [region, nil] {
                if let results = await lookup(id: id, country: country),
                   let url = hi(results.compactMap({ $0.artworkUrl100 }).first) {
                    urlCache[cacheKey] = url
                    return url
                }
            }
        }

        var answered = false   // did at least one search return a real answer?

        // Pass 1: search by track + artist (album-only searches often return a different release first).
        // Both the artist and the title must match. Among valid matches the exact album wins, so
        // deluxe/remaster/alternate releases don't win just because the API listed them first.
        if let results = await search(term: "\(title) \(artist)", entity: "song") {
            answered = true
            let matches = results.compactMap { r -> (score: Int, url: URL)? in
                guard let candidateTitle = r.trackName, artistMatches(r.artistName), let url = hi(r.artworkUrl100) else { return nil }
                let exactTitle = normalized(candidateTitle) == wantedTitle
                let coreTitle = core(candidateTitle) == wantedTitleCore
                let albumExact = albumKnown && r.collectionName.map(normalized) == wantedAlbum
                let albumCore = albumKnown && r.collectionName.map(core) == wantedAlbumCore
                // "Song (feat. X)" vs "Song" is accepted only when the album also matches,
                // so a live or alternate version's cover is never used for the studio track.
                guard exactTitle || (coreTitle && (albumExact || albumCore)) else { return nil }
                var score = 100
                if exactTitle { score += 10 }
                if albumExact { score += 50 } else if albumCore { score += 20 }
                return (score, url)
            }
            if let best = matches.max(by: { $0.score < $1.score }) {
                urlCache[cacheKey] = best.url
                return best.url
            }
        }

        // Pass 2: the cover belongs to the album, so look the album up directly. Requires both the
        // artist and the album name to match.
        if albumKnown, let results = await search(term: "\(album) \(artist)", entity: "album") {
            answered = true
            let matches = results.compactMap { r -> (score: Int, url: URL)? in
                guard let name = r.collectionName, artistMatches(r.artistName), let url = hi(r.artworkUrl100) else { return nil }
                if normalized(name) == wantedAlbum { return (150, url) }
                if core(name) == wantedAlbumCore { return (120, url) }
                return nil
            }
            if let best = matches.max(by: { $0.score < $1.score }) {
                urlCache[cacheKey] = best.url
                return best.url
            }
        }

        // Better to omit artwork than display an unrelated album cover.
        // Only remember the miss if the service actually answered; a network error is retried next poll.
        if answered { missCache[cacheKey] = Date() }
        return nil
    }
}

enum SpotifyPoll {
    case playing(Track)
    case paused(Track)
    case idle(String)     // Spotify answered, and nothing is playing (the song is assumed to be paused)
    case failed(String)   // couldn't ask, or Spotify refused; keeps the last song on screen as paused
}

enum SpotifySource {
    private static var cachedIconURL: URL?
    private static var didResolveIcon = false

    private struct LookupResponse: Decodable { let results: [LookupResult] }
    private struct LookupResult: Decodable {
        let artworkUrl512: String?
        let artworkUrl100: String?
    }

    /// The official Spotify app icon from Apple's App Store lookup, used as the small badge. Looked up once.
    static func appIconURL() async -> URL? {
        if didResolveIcon { return cachedIconURL }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: "324684580"),   // Spotify's App Store ID
            URLQueryItem(name: "entity", value: "software")
        ]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(LookupResponse.self, from: data),
              let result = decoded.results.first,
              let art = result.artworkUrl512 ?? result.artworkUrl100,
              let icon = URL(string: art) else {
            return nil            // not cached: a network blip shouldn't remove the badge for the whole session
        }
        cachedIconURL = icon
        didResolveIcon = true
        return icon
    }

    /// Asks Spotify what is playing and explains every way that can come back empty, so a silent failure
    /// shows up as a readable message in the app instead of "the RPC just doesn't appear".
    static func poll(token: String) async -> SpotifyPoll {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else {
            return .failed("Couldn't reach Spotify")
        }
        switch http.statusCode {
        case 200: break
        case 204: return .idle("Spotify says nothing is playing. Press play in Spotify (a Private Session hides playback)")
        case 401: return .failed("Spotify rejected the login. Log in to Spotify again")
        case 403:
            let endpointError = spotifyErrorMessage(data)
            let profile = await SpotifyProfileProbe.shared.check(token: token)
            let detail = endpointError.map { ": \($0)" } ?? ""
            return .failed("Spotify returned 403 for currently-playing\(detail). Profile check: \(profile). Check the app owner's Premium status, Development Mode allowlist, and app access in Spotify Dashboard.")
        case 429: return .failed("Spotify is rate limiting requests, retrying")
        default: return .failed("Spotify error (HTTP \(http.statusCode))")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failed("Couldn't read Spotify's answer")
        }
        if let kind = json["currently_playing_type"] as? String, kind != "track" {
            return .idle("Spotify is playing an ad or a podcast, not a song")
        }
        guard let item = json["item"] as? [String: Any] else {
            return .idle("Spotify is playing something that isn't a song")
        }

        let title = item["name"] as? String ?? "Unknown"
        let isPlaying = json["is_playing"] as? Bool ?? false
        let progressMs = json["progress_ms"] as? Int ?? 0

        let albumDict = item["album"] as? [String: Any]
        let albumName = albumDict?["name"] as? String ?? "Unknown Album"
        let albumArtist = (albumDict?["artists"] as? [[String: Any]])?
            .compactMap { $0["name"] as? String }.first

        var artistsString = "Unknown Artist"
        if let artists = item["artists"] as? [[String: Any]] {
            artistsString = artists.compactMap { $0["name"] as? String }.joined(separator: ", ")
        }

        let durationMs = item["duration_ms"] as? Int ?? 0

        var artworkURL: URL? = nil
        if let images = albumDict?["images"] as? [[String: Any]], let firstImage = images.first, let urlStr = firstImage["url"] as? String {
            artworkURL = URL(string: urlStr)
        }

        let track = Track(
            title: title,
            artist: artistsString,
            album: albumName,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: isPlaying,
            positionMs: progressMs,
            durationMs: durationMs,
            source: .spotify,
            albumArtist: albumArtist
        )
        return isPlaying ? .playing(track) : .paused(track)
    }

    /// Extracts Spotify's own error message instead of replacing every 403 with the same guess.
    private static func spotifyErrorMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
            return String(message.prefix(220))
        }
        if let message = json["error_description"] as? String { return String(message.prefix(220)) }
        if let message = json["message"] as? String { return String(message.prefix(220)) }
        return nil
    }

    static func current(token: String) async -> Track? {
        switch await poll(token: token) {
        case .playing(let t), .paused(let t): return t
        case .idle, .failed: return nil
        }
    }
}


/// Caches the /me diagnostic briefly so a persistent 403 does not trigger a second API request
/// on every five-second playback poll.
private actor SpotifyProfileProbe {
    static let shared = SpotifyProfileProbe()
    private var cached: (value: String, date: Date)?

    func check(token: String) async -> String {
        if let cached, Date().timeIntervalSince(cached.date) < 60 { return cached.value }
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 8
        let result: String
        if let (data, response) = try? await URLSession.shared.data(for: request),
           let http = response as? HTTPURLResponse {
            if http.statusCode == 200 {
                result = "/me succeeded (general API access works)"
            } else {
                var detail = ""
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                        detail = ": \(String(message.prefix(180)))"
                    } else if let message = json["error_description"] as? String {
                        detail = ": \(String(message.prefix(180)))"
                    }
                }
                result = "/me also returned HTTP \(http.statusCode)\(detail)"
            }
        } else {
            result = "could not reach /me"
        }
        cached = (result, Date())
        return result
    }
}
