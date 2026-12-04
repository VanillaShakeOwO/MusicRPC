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
}

public struct MusicRPCAttributes: Codable {
    public struct ContentState: Codable, Hashable {
        var trackTitle: String
        var artistName: String
        var isRunning: Bool
    }
    var appName: String = "Music RPC"
}

#if canImport(ActivityKit)
import ActivityKit
extension MusicRPCAttributes: ActivityAttributes {}
#endif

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
