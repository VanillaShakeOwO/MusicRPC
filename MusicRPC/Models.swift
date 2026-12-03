import Foundation

struct RPCConfig: Codable {
    var enabled: Bool = true
    var showAppleMusic: Bool = true
    var showSpotify: Bool = false
    var spotifyClientID: String = ""
    var applicationID: String = ""
    var status: String = "online"
    
    var activityName: String = "Music"
    var details: String = "{title}"
    var state: String = "{artist}"
    var largeText: String = "{album}"
    var idleText: String = "Idle"
    
    var showArtwork: Bool = true
    var showTimestamps: Bool = true
    var showSmallBadge: Bool = false
    var smallBadgeText: String = "{app}"
    var appleMusicAssetKey: String = "apple_music"
    var spotifyAssetKey: String = "spotify"
}

struct RPCTheme: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let activityName: String
    let details: String
    let state: String
    let largeText: String
    
    static let presets: [RPCTheme] = [
        RPCTheme(name: "Minimalist", activityName: "Listening to Music", details: "{title}", state: "{artist}", largeText: "{album}"),
        RPCTheme(name: "Gamer Vibe", activityName: "Vibing to {app}", details: "🎵 {title}", state: "👤 {artist}", largeText: "High Quality Audio"),
        RPCTheme(name: "Detailed Streamer", activityName: "{app} Audio Stream", details: "{title} by {artist}", state: "Album: {album}", largeText: "Playing Live")
    ]
}

enum MusicSource: String, Codable {
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
}

struct Track: Equatable {
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let isPlaying: Bool
    let positionMs: Int
    let durationMs: Int
    let source: MusicSource
}
