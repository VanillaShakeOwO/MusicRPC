import Foundation
import MediaPlayer
import Combine

enum AppleMusicSource {
    static func current() async -> Track? {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem else { return nil }
        
        let title = item.title ?? "Unknown Title"
        let artist = item.artist ?? "Unknown Artist"
        let album = item.albumTitle ?? "Unknown Album"
        let durationMs = Int(item.playbackDuration * 1000)
        let positionMs = Int(player.currentPlaybackTime * 1000)
        let isPlaying = player.playbackState == .playing
        
        var artworkURL: URL? = nil
        if let artwork = item.artwork, let image = artwork.image(at: CGSize(width: 300, height: 300)) {
            // Save temporary artwork file if needed or use cache path
            let tempDir = FileManager.default.temporaryDirectory
            let fileURL = tempDir.appendingPathComponent("artwork.jpg")
            if let data = image.jpegData(compressionQuality: 0.8) {
                try? data.write(to: fileURL)
                artworkURL = fileURL
            }
        }
        
        return Track(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            source: .appleMusic
        )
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
