import Foundation

/// Reads metadata exported by LayaRPC from inside the Laya process.
/// The shared file is deliberately app-specific; no system-wide player scraping is involved.
enum LayaAppGroupSource {
    private actor ArtworkCache {
        static let shared = ArtworkCache()
        private var key = ""
        private var value: URL?

        func artwork(title: String, artist: String) async -> URL? {
            let nextKey = "\(artist.lowercased())|\(title.lowercased())"
            if nextKey == key { return value }
            key = nextKey
            value = await YouTubeMusicSource.lookupArtwork(title: title, artist: artist)
            return value
        }
    }

    private static let groupID = "group.com.music.laya.38594F6UG8"
    private static let fileName = "laya-nowplaying.plist"
    private static let staleAfter: TimeInterval = 45

    static func current(now: Date = Date()) async -> Track? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            return nil
        }
        let file = container.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: file),
              let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let info = raw as? [String: Any],
              let title = info["title"] as? String, !title.isEmpty,
              let artist = info["artist"] as? String, !artist.isEmpty,
              let updatedAt = info["updatedAt"] as? Double,
              now.timeIntervalSince1970 - updatedAt >= -5,
              now.timeIntervalSince1970 - updatedAt <= staleAfter else {
            return nil
        }

        let album = info["album"] as? String ?? ""
        let duration = max(0, Int(((info["duration"] as? NSNumber)?.doubleValue ?? 0) * 1000))
        let elapsed = max(0, Int(((info["elapsed"] as? NSNumber)?.doubleValue ?? 0) * 1000))
        let playing = (info["isPlaying"] as? Bool) ?? true
        let artwork = await ArtworkCache.shared.artwork(title: title, artist: artist)
        return Track(title: title, artist: artist, album: album, artworkURL: artwork,
                     animatedArtworkURL: nil, isPlaying: playing, positionMs: elapsed,
                     durationMs: duration, source: .youtubeMusic, albumArtist: artist)
    }
}
