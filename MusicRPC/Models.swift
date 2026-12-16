import Foundation
import SwiftUI

final class SettingsStore: ObservableObject {
    @Published var config: RPCConfig {
        didSet { save() }
    }
    
    init() {
        if let data = UserDefaults.standard.data(forKey: "rpc_config"),
           let decoded = try? JSONDecoder().decode(RPCConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = RPCConfig()
        }
    }
    
    private func save() {
        if let encoded = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(encoded, forKey: "rpc_config")
        }
    }
}

/// Values the app ships with. The Spotify Client ID and the GitHub repository are fixed (not editable in the app).
enum AppDefaults {
    static let spotifyClientID = "873afc094816490fac364a36cbc31006"
    static let githubRepo = "https://github.com/VanillaShakeOwO/MusicRPC"
}

struct RPCConfig: Codable {
    var enabled: Bool = true
    var showAppleMusic: Bool = true
    var showSpotify: Bool = false
    var showYouTubeMusic: Bool = true
    var spotifyClientID: String = AppDefaults.spotifyClientID
    var applicationID: String = ""
    var status: String = "online"
    /// Discord activity type: 0 Playing, 2 Listening, 3 Watching, 5 Competing.
    var activityType: Int = 2
    var transitionStyle: String = "Instant" // Instant | Gentle
    var customBadgeEnabled: Bool = false
    var customBadgeURL: String = ""
    var customBadgeText: String = "{app}"
    
    // The activity name is what Discord shows next to "Listening to" in the member list and DM list (the mini
    // presence), so it defaults to the artist.
    var activityName: String = "{artist}"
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

    // Animated album artwork (user-supplied HTTPS URL to a GIF / WebP / AVIF)
    var animatedArtworkEnabled: Bool = false
    var animatedArtworkURL: String = ""
    var animatedArtworkFallbackToStatic: Bool = true

    // Automatic animated artwork for Apple Music (converted on the phone, hosted in the user's GitHub repo)
    var motionAutoEnabled: Bool = false
    var githubRepo: String = AppDefaults.githubRepo
    var githubBranch: String = "main"
    var githubFolder: String = "artwork"
    var motionAPIBase: String = "https://artwork.m8tec.top"

    // Covers that Apple's catalog doesn't have (local files, uploads, obscure releases) are taken from the
    // phone's own library and hosted in the same GitHub repo so Discord can show them.
    var hostLocalCovers: Bool = true

    // Lyrics screen: shifts every line earlier (negative) or later (positive), in seconds.
    var lyricsOffset: Double = 0

    // What the presence says while a song is paused (appended to line 2). Empty = nothing added.
    var pausedLabel: String = "Paused"

    // Lyrics look
    var lyricsFontSize: Double = 30
    var lyricsFontDesign: String = "rounded"      // rounded | default | serif | mono
    var lyricsAlignment: String = "left"          // left | center
    var lyricsLineSpacing: Double = 20
    var lyricsBlur: Double = 1.0                  // 0 = none, 2 = strong
    var lyricsKaraoke: Bool = true                // words fill as they are sung; off = the whole line lights up
    var lyricsMotion: Bool = true                 // drifting background and held-word swell

    var configVersion: Int = 3

    init() {}

    // Every key is optional when decoding, so settings saved by older versions of the app
    // (which don't have the newer keys) keep loading instead of resetting to defaults.
    enum CodingKeys: String, CodingKey {
        case enabled, showAppleMusic, showSpotify, showYouTubeMusic, spotifyClientID, applicationID, status
        case activityType, transitionStyle, customBadgeEnabled, customBadgeURL, customBadgeText
        case activityName, details, state, largeText, idleText
        case showArtwork, showTimestamps, showSmallBadge, smallBadgeText, appleMusicAssetKey, spotifyAssetKey
        case animatedArtworkEnabled, animatedArtworkURL, animatedArtworkFallbackToStatic
        case motionAutoEnabled, githubRepo, githubBranch, githubFolder, motionAPIBase, hostLocalCovers, lyricsOffset
        case pausedLabel, lyricsFontSize, lyricsFontDesign, lyricsAlignment, lyricsLineSpacing, lyricsBlur
        case lyricsKaraoke, lyricsMotion, configVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RPCConfig.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        showAppleMusic = try c.decodeIfPresent(Bool.self, forKey: .showAppleMusic) ?? d.showAppleMusic
        showSpotify = try c.decodeIfPresent(Bool.self, forKey: .showSpotify) ?? d.showSpotify
        showYouTubeMusic = try c.decodeIfPresent(Bool.self, forKey: .showYouTubeMusic) ?? d.showYouTubeMusic
        spotifyClientID = AppDefaults.spotifyClientID   // fixed; any stored value is ignored
        applicationID = try c.decodeIfPresent(String.self, forKey: .applicationID) ?? d.applicationID
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? d.status
        activityType = try c.decodeIfPresent(Int.self, forKey: .activityType) ?? d.activityType
        if ![0, 2, 3, 5].contains(activityType) { activityType = 2 }
        transitionStyle = try c.decodeIfPresent(String.self, forKey: .transitionStyle) ?? d.transitionStyle
        customBadgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .customBadgeEnabled) ?? d.customBadgeEnabled
        customBadgeURL = try c.decodeIfPresent(String.self, forKey: .customBadgeURL) ?? d.customBadgeURL
        customBadgeText = try c.decodeIfPresent(String.self, forKey: .customBadgeText) ?? d.customBadgeText
        let version = try c.decodeIfPresent(Int.self, forKey: .configVersion) ?? 1
        var name = try c.decodeIfPresent(String.self, forKey: .activityName) ?? d.activityName
        // Older versions defaulted to "Music". Move those to the artist so the mini presence shows it,
        // but leave a name the user wrote themselves alone.
        if version < 2, ["", "Music", "{app}", "Listening to Music"].contains(name) { name = d.activityName }
        activityName = name
        details = try c.decodeIfPresent(String.self, forKey: .details) ?? d.details
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? d.state
        largeText = try c.decodeIfPresent(String.self, forKey: .largeText) ?? d.largeText
        idleText = try c.decodeIfPresent(String.self, forKey: .idleText) ?? d.idleText
        showArtwork = try c.decodeIfPresent(Bool.self, forKey: .showArtwork) ?? d.showArtwork
        showTimestamps = try c.decodeIfPresent(Bool.self, forKey: .showTimestamps) ?? d.showTimestamps
        showSmallBadge = try c.decodeIfPresent(Bool.self, forKey: .showSmallBadge) ?? d.showSmallBadge
        smallBadgeText = try c.decodeIfPresent(String.self, forKey: .smallBadgeText) ?? d.smallBadgeText
        appleMusicAssetKey = try c.decodeIfPresent(String.self, forKey: .appleMusicAssetKey) ?? d.appleMusicAssetKey
        spotifyAssetKey = try c.decodeIfPresent(String.self, forKey: .spotifyAssetKey) ?? d.spotifyAssetKey
        animatedArtworkEnabled = try c.decodeIfPresent(Bool.self, forKey: .animatedArtworkEnabled) ?? d.animatedArtworkEnabled
        animatedArtworkURL = try c.decodeIfPresent(String.self, forKey: .animatedArtworkURL) ?? d.animatedArtworkURL
        animatedArtworkFallbackToStatic = try c.decodeIfPresent(Bool.self, forKey: .animatedArtworkFallbackToStatic) ?? d.animatedArtworkFallbackToStatic
        motionAutoEnabled = try c.decodeIfPresent(Bool.self, forKey: .motionAutoEnabled) ?? d.motionAutoEnabled
        githubRepo = AppDefaults.githubRepo             // fixed; any stored value is ignored
        githubBranch = try c.decodeIfPresent(String.self, forKey: .githubBranch) ?? d.githubBranch
        githubFolder = try c.decodeIfPresent(String.self, forKey: .githubFolder) ?? d.githubFolder
        motionAPIBase = try c.decodeIfPresent(String.self, forKey: .motionAPIBase) ?? d.motionAPIBase
        hostLocalCovers = try c.decodeIfPresent(Bool.self, forKey: .hostLocalCovers) ?? d.hostLocalCovers
        lyricsOffset = try c.decodeIfPresent(Double.self, forKey: .lyricsOffset) ?? d.lyricsOffset
        pausedLabel = try c.decodeIfPresent(String.self, forKey: .pausedLabel) ?? d.pausedLabel
        lyricsFontSize = try c.decodeIfPresent(Double.self, forKey: .lyricsFontSize) ?? d.lyricsFontSize
        lyricsFontDesign = try c.decodeIfPresent(String.self, forKey: .lyricsFontDesign) ?? d.lyricsFontDesign
        lyricsAlignment = try c.decodeIfPresent(String.self, forKey: .lyricsAlignment) ?? d.lyricsAlignment
        lyricsLineSpacing = try c.decodeIfPresent(Double.self, forKey: .lyricsLineSpacing) ?? d.lyricsLineSpacing
        lyricsBlur = try c.decodeIfPresent(Double.self, forKey: .lyricsBlur) ?? d.lyricsBlur
        lyricsKaraoke = try c.decodeIfPresent(Bool.self, forKey: .lyricsKaraoke) ?? d.lyricsKaraoke
        lyricsMotion = try c.decodeIfPresent(Bool.self, forKey: .lyricsMotion) ?? d.lyricsMotion
        configVersion = 3
    }

    private static let defaults = RPCConfig()
}

enum MusicSource: String, Codable {
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
    case soundcloud = "SoundCloud"
    case youtubeMusic = "YouTube Music"
}

struct Track: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let animatedArtworkURL: URL?
    let isPlaying: Bool
    let positionMs: Int
    let durationMs: Int
    let source: MusicSource
    var albumArtist: String? = nil

    /// The same song, frozen: used when the player reports nothing playing and we assume it was paused.
    func pausedCopy() -> Track {
        Track(title: title, artist: artist, album: album, artworkURL: artworkURL,
              animatedArtworkURL: animatedArtworkURL, isPlaying: false, positionMs: positionMs,
              durationMs: durationMs, source: source, albumArtist: albumArtist)
    }
}


enum Keychain {
    static func set(_ value: String, for key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: data
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct PresencePayload {
    let applicationID: String
    let name: String
    let details: String
    let state: String
    let largeImage: String?
    let largeText: String?
    let smallImage: String?
    let smallText: String?
    let startTimestamp: Int?
    let endTimestamp: Int?
    let status: String
    var activityType: Int = 2
}
