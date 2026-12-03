import Foundation
import MediaPlayer
import Combine

enum AppleMusicSource {
    private static var urlCache: [String: URL] = [:]

    static func current() async -> Track? {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem else { return nil }
        
        let title = item.title ?? "Unknown Title"
        let artist = item.artist ?? "Unknown Artist"
        let album = item.albumTitle ?? "Unknown Album"
        let durationMs = Int(item.playbackDuration * 1000)
        let positionMs = Int(player.currentPlaybackTime * 1000)
        let isPlaying = player.playbackState == .playing
        
        // 1. Fetch standard high-res static artwork via iTunes Search API fallback
        let artworkURL = await fetchHostedArtworkURL(title: title, artist: artist, album: album)
        
        // 2. Check for animated artwork video asset URL if supported by the system
        var animatedArtworkURL: URL? = nil
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            // Note: MPMediaItemAnimatedArtwork provides local video file URLs for animated covers
            if let animatedArt = item.value(forKey: "animatedArtwork") as? MPMediaItemAnimatedArtwork {
                // If an animated video asset handler is available, request its URL
                // (Implementation relies on the system animated artwork provider block)
            }
        }
        #endif
        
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
