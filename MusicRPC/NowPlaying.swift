import Foundation
import MediaPlayer

enum AppleMusicSource {
    @MainActor
    static func current() async -> Track? {
        let player = MPMusicPlayerController.systemMusicPlayer
        guard player.playbackState == .playing,
              let mediaItem = player.nowPlayingItem else {
            return nil
        }
        
        let title = mediaItem.title ?? "Unknown Title"
        let artist = mediaItem.artist ?? "Unknown Artist"
        let album = mediaItem.albumTitle ?? "Unknown Album"
        let durationMs = Int(mediaItem.playbackDuration * 1000)
        let positionMs = Int(player.currentPlaybackTime * 1000)
        
        var artworkURL: URL? = nil
        // MPMusicPlayerController exposes artwork via MPMediaItemArtwork
        if let artwork = mediaItem.artwork {
            // We can generate a placeholder or use a data URL if needed, but for standard RPC we can pass nil or handle artwork accordingly
        }

        return Track(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: true,
            positionMs: positionMs,
            durationMs: durationMs,
            source: .appleMusic
        )
    }
}

enum SpotifySource {
    static func current(token: String) async -> Track? {
        guard let url = URL(string: "https://api.spotify.com/v1/me/player/currently-playing") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = json["item"] as? [String: Any],
              let isPlaying = json["is_playing"] as? Bool, isPlaying,
              let name = item["name"] as? String,
              let albumObj = item["album"] as? [String: Any],
              let artistsArr = item["artists"] as? [[String: Any]],
              let artistName = artistsArr.first?["name"] as? String,
              let images = albumObj["images"] as? [[String: Any]],
              let imgURLStr = images.first?["url"] as? String else {
            return nil
        }
        
        let albumName = albumObj["name"] as? String ?? ""
        let durationMs = item["duration_ms"] as? Int ?? 0
        let progressMs = json["progress_ms"] as? Int ?? 0
        let artworkURL = URL(string: imgURLStr)
        
        return Track(
            title: name,
            artist: artistName,
            album: albumName,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: true,
            positionMs: progressMs,
            durationMs: durationMs,
            source: .spotify
        )
    }
}
