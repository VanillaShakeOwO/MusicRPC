import Foundation
import MediaPlayer
import MusicKit

enum AppleMusicSource {
    @MainActor
    static func current() async -> Track? {
        let player = ApplicationMusicPlayer.shared
        guard let entry = player.queue.currentEntry,
              let song = entry.item else {
            return nil
        }
        
        let title = song.title
        let artist = song.artistName
        let album = song.albumTitle ?? ""
        let durationMs = Int((song.duration ?? 0) * 1000)
        let positionMs = Int(player.playbackTime * 1000)
        let isPlaying = (player.state.playbackStatus == .playing)
        
        var artworkURL: URL? = nil
        if let artwork = song.artwork {
            artworkURL = artwork.url(width: 512, height: 512)
        }
        
        var animatedArtworkURL: URL? = nil
        if let motionArtwork = song.artwork {
            animatedArtworkURL = motionArtwork.url(width: 512, height: 512)
        }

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
