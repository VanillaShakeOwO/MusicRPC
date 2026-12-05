import Foundation
import MediaPlayer
import Combine

/// Where artwork comes from today:
///  * Apple Music: the title/artist/album come from MPMusicPlayerController.systemMusicPlayer. The cover image
///    is NOT taken from MPMediaItem.artwork (a local, static UIImage that Discord cannot fetch). Instead
///    `fetchHostedArtworkURL` looks the song up on the iTunes Search API and returns a static 600x600 JPEG URL.
///  * Spotify: the static album image URL from the Web API.
/// Neither path returns animated artwork. `Track.animatedArtworkURL` is therefore always nil here; animated
/// artwork comes from the user's own URL template (see AnimatedArtwork.swift). Apple Music's proprietary
/// Motion Artwork is not exposed by MediaPlayer or MusicKit (MPMediaItemAnimatedArtwork is for apps that
/// *provide* animated artwork for their own Now Playing card, not for reading Apple's).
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
        guard let item = player.nowPlayingItem else { return nil }
        
        let title = item.title ?? "Unknown Title"
        let artist = item.artist ?? "Unknown Artist"
        let album = item.albumTitle ?? "Unknown Album"
        let durationMs = Int(item.playbackDuration * 1000)
        let positionMs = Int(player.currentPlaybackTime * 1000)
        let isPlaying = player.playbackState == .playing
        
        let artworkURL = await fetchHostedArtworkURL(title: title, artist: artist, album: album)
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

    private static func fetchHostedArtworkURL(title: String, artist: String, album: String) async -> URL? {
        let cacheKey = "\(normalized(artist))|\(normalized(album))|\(normalized(title))"
        if let cached = urlCache[cacheKey] { return cached }
        // A song with no reliable match is not searched again on every 5 s poll.
        if let missed = missCache[cacheKey], Date().timeIntervalSince(missed) < 120 { return nil }

        // Search by track + artist, not album alone. Album-only searches often return
        // a different song or a similarly named release as the first result.
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(title) \(artist)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "50")
        ]
        guard let searchURL = components.url,
              let (data, response) = try? await URLSession.shared.data(from: searchURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data) else {
            return nil
        }

        let wantedTitle = normalized(title)
        let wantedArtist = normalized(artist)
        let wantedAlbum = normalized(album)

        // Reject candidates unless both track title and artist match. Among valid
        // matches, prefer the exact album so deluxe/remaster/alternate releases do
        // not win merely because the API happened to list them first.
        let matches = decoded.results.compactMap { result -> (score: Int, url: URL)? in
            guard let candidateTitle = result.trackName,
                  let candidateArtist = result.artistName,
                  let artwork = result.artworkUrl100,
                  normalized(candidateTitle) == wantedTitle else { return nil }

            let candidateArtistNormalized = normalized(candidateArtist)
            let artistMatches = candidateArtistNormalized == wantedArtist ||
                wantedArtist.contains(candidateArtistNormalized) ||
                candidateArtistNormalized.contains(wantedArtist)
            guard artistMatches else { return nil }

            var score = 100
            if !wantedAlbum.isEmpty, wantedAlbum != normalized("Unknown Album"),
               let candidateAlbum = result.collectionName,
               normalized(candidateAlbum) == wantedAlbum {
                score += 50
            }
            let highResolution = artwork.replacingOccurrences(of: "100x100bb", with: "600x600bb")
            guard let url = URL(string: highResolution) else { return nil }
            return (score, url)
        }

        guard let bestMatch = matches.max(by: { $0.score < $1.score }) else {
            // Better to omit artwork than display an unrelated album cover.
            missCache[cacheKey] = Date()
            return nil
        }
        urlCache[cacheKey] = bestMatch.url
        return bestMatch.url
    }
}

enum SpotifySource {
    static func current(token: String) async -> Track? {
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = json["item"] as? [String: Any] else {
            return nil
        }
        
        let title = item["name"] as? String ?? "Unknown"
        let isPlaying = json["is_playing"] as? Bool ?? false
        let progressMs = json["progress_ms"] as? Int ?? 0
        
        let albumDict = item["album"] as? [String: Any]
        let albumName = albumDict?["name"] as? String ?? "Unknown Album"
        
        var artistsString = "Unknown Artist"
        if let artists = item["artists"] as? [[String: Any]] {
            artistsString = artists.compactMap { $0["name"] as? String }.joined(separator: ", ")
        }
        
        let durationMs = item["duration_ms"] as? Int ?? 0
        
        var artworkURL: URL? = nil
        if let images = albumDict?["images"] as? [[String: Any]], let firstImage = images.first, let urlStr = firstImage["url"] as? String {
            artworkURL = URL(string: urlStr)
        }
        
        return Track(
            title: title,
            artist: artistsString,
            album: albumName,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: isPlaying,
            positionMs: progressMs,
            durationMs: durationMs,
            source: .spotify
        )
    }
}
