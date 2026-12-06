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

    // Animated album artwork (user-supplied HTTPS URL to a GIF / WebP / AVIF)
    var animatedArtworkEnabled: Bool = false
    var animatedArtworkURL: String = ""
    var animatedArtworkFallbackToStatic: Bool = true

    // Automatic animated artwork for Apple Music (converted on the phone, hosted in the user's GitHub repo)
    var motionAutoEnabled: Bool = false
    var githubRepo: String = ""
    var githubBranch: String = "main"
    var githubFolder: String = "artwork"
    var motionAPIBase: String = "https://artwork.m8tec.top"

    // Covers that Apple's catalog doesn't have (local files, uploads, obscure releases) are taken from the
    // phone's own library and hosted in the same GitHub repo so Discord can show them.
    var hostLocalCovers: Bool = true

    // Lyrics screen: shifts every line earlier (negative) or later (positive), in seconds.
    var lyricsOffset: Double = 0

    init() {}

    // Every key is optional when decoding, so settings saved by older versions of the app
    // (which don't have the newer keys) keep loading instead of resetting to defaults.
    enum CodingKeys: String, CodingKey {
        case enabled, showAppleMusic, showSpotify, spotifyClientID, applicationID, status
        case activityName, details, state, largeText, idleText
        case showArtwork, showTimestamps, showSmallBadge, smallBadgeText, appleMusicAssetKey, spotifyAssetKey
        case animatedArtworkEnabled, animatedArtworkURL, animatedArtworkFallbackToStatic
        case motionAutoEnabled, githubRepo, githubBranch, githubFolder, motionAPIBase, hostLocalCovers, lyricsOffset
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RPCConfig.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        showAppleMusic = try c.decodeIfPresent(Bool.self, forKey: .showAppleMusic) ?? d.showAppleMusic
        showSpotify = try c.decodeIfPresent(Bool.self, forKey: .showSpotify) ?? d.showSpotify
        spotifyClientID = try c.decodeIfPresent(String.self, forKey: .spotifyClientID) ?? d.spotifyClientID
        applicationID = try c.decodeIfPresent(String.self, forKey: .applicationID) ?? d.applicationID
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? d.status
        activityName = try c.decodeIfPresent(String.self, forKey: .activityName) ?? d.activityName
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
        githubRepo = try c.decodeIfPresent(String.self, forKey: .githubRepo) ?? d.githubRepo
        githubBranch = try c.decodeIfPresent(String.self, forKey: .githubBranch) ?? d.githubBranch
        githubFolder = try c.decodeIfPresent(String.self, forKey: .githubFolder) ?? d.githubFolder
        motionAPIBase = try c.decodeIfPresent(String.self, forKey: .motionAPIBase) ?? d.motionAPIBase
        hostLocalCovers = try c.decodeIfPresent(Bool.self, forKey: .hostLocalCovers) ?? d.hostLocalCovers
        lyricsOffset = try c.decodeIfPresent(Double.self, forKey: .lyricsOffset) ?? d.lyricsOffset
    }

    private static let defaults = RPCConfig()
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
}
