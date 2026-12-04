import Foundation
import MediaPlayer
import Combine

enum AppleMusicSource {
    private static var urlCache: [String: URL] = [:]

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
            source: .appleMusic
        )
    }

    private static func fetchHostedArtworkURL(title: String, artist: String, album: String) async -> URL? {
        let cacheKey = "\(artist)|\(album)|\(title)"
        if let cached = urlCache[cacheKey] {
            return cached
        }

        let query = "\(artist) \(album != "Unknown Album" ? album : title)"
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let searchURL = URL(string: "https://itunes.apple.com/search?term=\(encoded)&entity=song&limit=1") else {
            return nil
        }

        guard let (data, _) = try? await URLSession.shared.data(from: searchURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let artStr = first["artworkUrl100"] as? String else {
            return nil
        }

        let highResStr = artStr.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        if let finalURL = URL(string: highResStr) {
            urlCache[cacheKey] = finalURL
            return finalURL
        }
        return nil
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
